import {readFileSync,readdirSync,realpathSync,lstatSync,rmSync} from 'node:fs';
import {join,dirname,sep} from 'node:path';
import {privateDirectory} from './core.mjs';
import {recordingCandidates} from './downloader.mjs';

export const MAX_ANIMATED_BYTES=8*1024*1024;
export function videoCandidates(entries,track){
 return recordingCandidates(entries,track).filter(item=>{
  const title=String(item.title||'');
  return /official\s+(?:music\s+)?video|\b(?:mv|pv)\b|официальный\s+клип|\bклип\b/i.test(title)&&!/\b(?:lyrics?|audio|visuali[sz]er|teaser|trailer|shorts?|behind the scenes)\b|тизер|текст песни/i.test(title)&&Number(item.duration)>=30;
 });
}
export function clipStart(duration){return Math.max(0,Math.min(45,Math.floor(Number(duration)*0.25),Number(duration)-9))}
function environment(downloader){return {PATH:dirname(process.execPath)+':/usr/local/bin:/usr/bin:/bin',LANG:'en_US.UTF-8',http_proxy:downloader.proxy,https_proxy:downloader.proxy,HTTP_PROXY:downloader.proxy,HTTPS_PROXY:downloader.proxy}}
export async function prepareAnimatedArtwork(track,{downloader,signal}={}){
 const folder=privateDirectory(join(downloader.directory,'animated',crypto.randomUUID()));
 try{
  const options={signal,timeout:90000,env:environment(downloader)};
  const search=await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--flat-playlist','--dump-single-json','--skip-download','--','ytsearch8:'+track.artist+' '+track.title+' official music video'],options);
  const candidate=videoCandidates(JSON.parse(search.stdout).entries||[],track)[0];
  if(!candidate)return null;
  const url='https://www.youtube.com/watch?v='+candidate.id;
  await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--no-playlist','--downloader','native','--no-progress','--quiet','--max-filesize','30M','--match-filters','!is_live & duration >= 30 & duration <= 1800','-f','bestvideo[height<=720][filesize<30M][protocol^=http]/bestvideo[height<=480][filesize_approx<30M][protocol^=http]/bestvideo[height<=360][protocol^=http]/best[height<=360][protocol^=http]','--paths',folder,'--output','source.%(ext)s','--',url],{...options,cwd:folder});
  const file=readdirSync(folder).find(name=>/^source\.(mp4|webm|mkv)$/.test(name));
  if(!file)throw Error('Video source unavailable');
  const input=realpathSync(join(folder,file));
  if(!input.startsWith(realpathSync(folder)+sep)||!lstatSync(input).isFile()||lstatSync(join(folder,file)).isSymbolicLink()||lstatSync(input).size>30*1024*1024)throw Error('Video source too large');
  const output=join(folder,'cover.mp4');
  await downloader.execute(downloader.tools.ffmpeg,['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-ss',String(clipStart(candidate.duration)),'-i',input,'-t','8','-map','0:v:0','-an','-sn','-dn','-map_metadata','-1','-vf','scale=720:960:force_original_aspect_ratio=increase,crop=720:960,setsar=1,fps=24','-c:v','libx264','-preset','fast','-profile:v','main','-pix_fmt','yuv420p','-crf','24','-maxrate','1800k','-bufsize','3600k','-movflags','+faststart','-fs',String(MAX_ANIMATED_BYTES),'-y',output],{...options,timeout:60000});
  const probe=await downloader.execute(downloader.tools.ffprobe,['-v','error','-protocol_whitelist','file,pipe','-show_entries','format=duration:stream=codec_name,codec_type,width,height','-of','json',output],{...options,timeout:10000});
  const meta=JSON.parse(probe.stdout),video=meta.streams?.find(s=>s.codec_type==='video'),duration=Number(meta.format?.duration),bytes=readFileSync(output);
  if(!video||video.codec_name!=='h264'||video.width!==720||video.height!==960||meta.streams.some(s=>s.codec_type==='audio')||duration<6||duration>9||!bytes.length||bytes.length>MAX_ANIMATED_BYTES)throw Error('Invalid animated artwork');
  return {bytes,source:url};
 }finally{rmSync(folder,{recursive:true,force:true})}
}
