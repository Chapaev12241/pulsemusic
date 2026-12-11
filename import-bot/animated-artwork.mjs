import {readFileSync,readdirSync,realpathSync,lstatSync,rmSync,writeFileSync} from 'node:fs';
import {join,dirname,sep} from 'node:path';
import {privateDirectory} from './core.mjs';
import {publicRead} from './tunemir.mjs';
import {recordingCandidates,recordingTitle} from './downloader.mjs';
import {discoverOfficialMusicVideos,musicVideoTitle} from './video-discovery.mjs';
import {recordingKey,importArtistMatches} from './request.mjs';

export const MAX_ANIMATED_BYTES=8*1024*1024;
export function videoCandidates(entries,track){
 return recordingCandidates(entries,track).filter(item=>{
  const title=String(item.title||'');
  return /official\s+(?:music\s+)?video|\b(?:mv|pv)\b|официальный\s+клип|\bклип\b/i.test(title)&&!/\b(?:lyrics?|audio|visuali[sz]er|teaser|trailer|shorts?|behind the scenes)\b|тизер|текст песни/i.test(title)&&Number(item.duration)>=30;
 });
}
export function clipStart(duration){return Math.max(0,Math.min(45,Math.floor(Number(duration)*0.25),Number(duration)-9))}
function environment(downloader){return {PATH:dirname(process.execPath)+':/usr/local/bin:/usr/bin:/bin',LANG:'en_US.UTF-8',http_proxy:downloader.proxy,https_proxy:downloader.proxy,HTTP_PROXY:downloader.proxy,HTTPS_PROXY:downloader.proxy}}
async function prepareMusicVideoArtwork(track,{downloader,signal}={}){
 const folder=privateDirectory(join(downloader.directory,'animated',crypto.randomUUID()));
 try{
  const options={signal,timeout:90000,env:environment(downloader)};
  const search=await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--flat-playlist','--dump-single-json','--skip-download','--','ytsearch8:'+track.artist+' '+track.title+' official music video'],options);
  const candidate=videoCandidates(JSON.parse(search.stdout).entries||[],track)[0];
  if(!candidate)return null;
  const url='https://www.youtube.com/watch?v='+candidate.id;
  await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--no-playlist','--downloader','ffmpeg','--download-sections','*'+clipStart(candidate.duration)+'-'+(clipStart(candidate.duration)+8),'--force-keyframes-at-cuts','--ffmpeg-location',downloader.tools.ffmpeg,'--downloader-args','ffmpeg_i:-protocol_whitelist http,https,tcp,tls,crypto,pipe','--downloader-args','ffmpeg_o:-fs 20971520','--no-progress','--quiet','--match-filters','!is_live & duration >= 30 & duration <= 1800','-f','bestvideo[height<=720][protocol^=http]/best[height<=720][protocol^=http]','--paths',folder,'--output','source.%(ext)s','--',url],{...options,cwd:folder});
  const file=readdirSync(folder).find(name=>/^source\.(mp4|webm|mkv)$/.test(name));
  if(!file)throw Error('Video source unavailable');
  const input=realpathSync(join(folder,file));
  if(!input.startsWith(realpathSync(folder)+sep)||!lstatSync(input).isFile()||lstatSync(join(folder,file)).isSymbolicLink()||lstatSync(input).size>30*1024*1024)throw Error('Video source too large');
  const output=join(folder,'cover.mp4');
  await downloader.execute(downloader.tools.ffmpeg,['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-i',input,'-t','8','-map','0:v:0','-an','-sn','-dn','-map_metadata','-1','-vf','scale=720:960:force_original_aspect_ratio=increase,crop=720:960,setsar=1,fps=24','-c:v','libx264','-preset','fast','-profile:v','main','-pix_fmt','yuv420p','-crf','24','-maxrate','1800k','-bufsize','3600k','-movflags','+faststart','-fs',String(MAX_ANIMATED_BYTES),'-y',output],{...options,timeout:60000});
  const probe=await downloader.execute(downloader.tools.ffprobe,['-v','error','-protocol_whitelist','file,pipe','-show_entries','format=duration:stream=codec_name,codec_type,width,height','-of','json',output],{...options,timeout:10000});
  const meta=JSON.parse(probe.stdout),video=meta.streams?.find(s=>s.codec_type==='video'),duration=Number(meta.format?.duration),bytes=readFileSync(output);
  if(!video||video.codec_name!=='h264'||video.width!==720||video.height!==960||meta.streams.some(s=>s.codec_type==='audio')||duration<6||duration>9||!bytes.length||bytes.length>MAX_ANIMATED_BYTES)throw Error('Invalid animated artwork');
  return {bytes,source:url,kind:'music-video'};
 }finally{rmSync(folder,{recursive:true,force:true})}
}

export const DEFAULT_ARTWORK_URL='https://pulse-vibe-music.desyatnichenkoiosyf2.chatgpt.site/icons/pulse-512.png';
function imageExtension(bytes){if(bytes[0]===255&&bytes[1]===216&&bytes[2]===255)return 'jpg';if(bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])))return 'png';if(bytes.subarray(0,4).toString()==='RIFF'&&bytes.subarray(8,12).toString()==='WEBP')return 'webp';throw Error('Cover is not a JPEG, PNG or WebP image')}
function placeholderPixels(){const width=720,height=960,header=Buffer.from(`P6\n${width} ${height}\n255\n`),pixels=Buffer.alloc(width*height*3);for(let y=0;y<height;y++)for(let x=0;x<width;x++){const at=(y*width+x)*3,distance=Math.hypot(x-width*.5,(y-height*.5)*.85),ring=Math.abs(distance-190)<9,center=distance<16;pixels[at]=ring||center?165:Math.round(19+20*y/height);pixels[at+1]=ring||center?146:Math.round(22+12*y/height);pixels[at+2]=ring||center?237:Math.round(37+27*y/height)}return Buffer.concat([header,pixels])}
export async function prepareCoverAnimation(track,{downloader,signal,read=publicRead}={}){
 const folder=privateDirectory(join(downloader.directory,'animated',crypto.randomUUID()));
 try{
  const options={signal,timeout:20000,env:environment(downloader)};let input,source,kind;
  for(const url of [...new Set([track.artwork,DEFAULT_ARTWORK_URL].filter(Boolean))]){
   if(signal?.aborted)throw Error('Задание отменено');
   try{const result=await read(url,{max:5*1024*1024,signal}),bytes=result.bytes;if(!bytes.length||bytes.length>5*1024*1024)throw Error('Image size invalid');const extension=imageExtension(bytes);input=join(folder,'static.'+extension);writeFileSync(input,bytes,{mode:0o600});const inspected=await downloader.execute(downloader.tools.ffprobe,['-v','error','-protocol_whitelist','file,pipe','-show_entries','stream=codec_type,codec_name,width,height','-of','json',input],options);const meta=JSON.parse(inspected.stdout),image=meta.streams?.find(item=>item.codec_type==='video');if(!image||!['mjpeg','png','webp'].includes(image.codec_name)||image.width<64||image.height<64||image.width>8192||image.height>8192||image.width*image.height>20000000)throw Error('Image dimensions invalid');source=url;kind=url===track.artwork&&url!==DEFAULT_ARTWORK_URL?'cover-animation':'placeholder-animation';break}catch(error){input=undefined;if(signal?.aborted)throw error}
  }
  if(!input){input=join(folder,'placeholder.ppm');writeFileSync(input,placeholderPixels(),{mode:0o600});source='pulse:generated-cover';kind='placeholder-animation'}
  const output=join(folder,'cover.mp4');
  const filter="scale=1440:1920:force_original_aspect_ratio=increase,crop=1440:1920,setsar=1,zoompan=z='1.03-0.03*cos(2*PI*on/191)':x='iw/2-iw/zoom/2':y='ih/2-ih/zoom/2':d=192:s=720x960:fps=24";
  await downloader.execute(downloader.tools.ffmpeg,['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-i',input,'-t','8','-frames:v','192','-map','0:v:0','-an','-sn','-dn','-map_metadata','-1','-vf',filter,'-c:v','libx264','-preset','fast','-profile:v','main','-pix_fmt','yuv420p','-crf','23','-maxrate','1800k','-bufsize','3600k','-movflags','+faststart','-fs',String(MAX_ANIMATED_BYTES),'-y',output],{...options,timeout:90000});
  const probe=await downloader.execute(downloader.tools.ffprobe,['-v','error','-protocol_whitelist','file,pipe','-show_entries','format=duration:stream=codec_name,codec_type,width,height','-of','json',output],options),meta=JSON.parse(probe.stdout),video=meta.streams?.find(item=>item.codec_type==='video'),duration=Number(meta.format?.duration),bytes=readFileSync(output);
  if(!video||video.codec_name!=='h264'||video.width!==720||video.height!==960||meta.streams.some(item=>item.codec_type==='audio')||duration<7.9||duration>8.1||!bytes.length||bytes.length>MAX_ANIMATED_BYTES)throw Error('Invalid cover animation');
  return {bytes,source,kind};
 }finally{rmSync(folder,{recursive:true,force:true})}
}
// Verified against the host's own artist-upload anniversary article. No guessed mirrors or fan edits.
export const VERIFIED_MUSIC_VIDEOS=Object.freeze([{artist:'YOASOBI',title:'アイドル',url:'https://www.nicovideo.jp/watch/sm42070239',id:'sm42070239',uploaderId:'86488427',provenance:'https://originalnews.nico/458123'}]);
export function verifiedMusicVideo(track){return VERIFIED_MUSIC_VIDEOS.find(item=>importArtistMatches(track.artist,item.artist)&&recordingKey(recordingTitle(track.title))===recordingKey(item.title))}
export function verifiedVideoMetadata(meta,source){const key=recordingKey(musicVideoTitle(meta.title)),author=['vimeo','vk','rutube'].includes(source.provider)?String(meta.uploader_url||'').replace(/\/$/,'')===source.profile:String(meta.uploader_id)===source.uploaderId;return String(meta.id)===source.id&&author&&(meta.availability==='public'||['vimeo','vk','rutube'].includes(source.provider)&&meta.availability==null)&&!meta.is_live&&!meta.was_live&&Number(meta.duration)>=53&&Number(meta.duration)<=1800&&[recordingKey(source.title),recordingKey(source.artist)+recordingKey(source.title)].includes(key)}
async function prepareVerifiedMusicVideo(track,source,{downloader,signal}){
 const folder=privateDirectory(join(downloader.directory,'animated',crypto.randomUUID()));
 try{
  const options={signal,timeout:240000,env:environment(downloader)};
  const details=await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--no-playlist','--skip-download','--dump-single-json','--',source.url],{...options,timeout:45000});if(!verifiedVideoMetadata(JSON.parse(details.stdout),source))throw Error('Video uploader or title did not match the verified source');
  // Native HLS is required here: direct remote ffmpeg sections produced invalid NAL units in a real test.
  // yt-dlp fetches and handles the source's ordinary public, non-DRM HLS rendition; no login/cookies.
  await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--no-playlist','--downloader','native','--downloader','dash,m3u8:native','--concurrent-fragments','4','--no-progress','--quiet','--max-filesize','60M','--match-filters','!is_live & duration >= 53 & duration <= 1800','-f','bestvideo[height<=720]/best[height<=720]','--write-info-json','--paths',folder,'--output','source.%(ext)s','--',source.url],{...options,cwd:folder});
  const metadataFile=readdirSync(folder).find(name=>/^source\.info\.json$/.test(name));if(!metadataFile)throw Error('Verified video metadata missing');const meta=JSON.parse(readFileSync(join(folder,metadataFile),'utf8'));if(!verifiedVideoMetadata(meta,source))throw Error('Video uploader or title did not match the verified source');
  const file=readdirSync(folder).find(name=>/^source\.(mp4|webm|mkv)$/.test(name));if(!file)throw Error('Verified video source unavailable');const input=realpathSync(join(folder,file));if(!input.startsWith(realpathSync(folder)+sep)||!lstatSync(input).isFile()||lstatSync(join(folder,file)).isSymbolicLink()||lstatSync(input).size>60*1024*1024)throw Error('Video source too large');
  const output=join(folder,'cover.mp4');await downloader.execute(downloader.tools.ffmpeg,['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-ss','45','-i',input,'-t','8','-map','0:v:0','-an','-sn','-dn','-map_metadata','-1','-vf','scale=720:960:force_original_aspect_ratio=increase,crop=720:960,setsar=1,fps=24','-c:v','libx264','-preset','fast','-profile:v','main','-pix_fmt','yuv420p','-crf','24','-maxrate','1800k','-bufsize','3600k','-movflags','+faststart','-fs',String(MAX_ANIMATED_BYTES),'-y',output],{...options,timeout:60000});
  const probe=await downloader.execute(downloader.tools.ffprobe,['-v','error','-protocol_whitelist','file,pipe','-show_entries','format=duration:stream=codec_name,codec_type,width,height','-of','json',output],{...options,timeout:10000}),inspected=JSON.parse(probe.stdout),video=inspected.streams?.find(item=>item.codec_type==='video'),duration=Number(inspected.format?.duration),bytes=readFileSync(output);
  if(!video||video.codec_name!=='h264'||video.width!==720||video.height!==960||inspected.streams.some(item=>item.codec_type==='audio')||duration<7.9||duration>8.1||!bytes.length||bytes.length>MAX_ANIMATED_BYTES)throw Error('Invalid verified music-video clip');
  return {bytes,source:source.url,kind:'music-video',provenance:source.provenance};
 }finally{rmSync(folder,{recursive:true,force:true})}
}

const appleVideoCatalogs=new Map();
async function prepareAppleVideoArtwork(track,{downloader,signal,read=publicRead}={}){
 // Search the full artist video catalog: combined title queries often omit exact matches.
 let candidate;
 // Regional music-video catalogs differ; try exact recordings in each market.
 for(const country of ['us','jp','kr','ru','gb']){
  const key=recordingKey(track.artist)+':'+country;
  let items=appleVideoCatalogs.get(key);
  if(!items){
   try{const query=new URLSearchParams({term:track.artist,entity:'musicVideo',limit:'200',country});const response=await read('https://itunes.apple.com/search?'+query,{max:2*1024*1024,signal});items=JSON.parse(response.bytes.toString('utf8')).results||[];if(appleVideoCatalogs.size>=256)appleVideoCatalogs.clear();appleVideoCatalogs.set(key,items)}catch(error){if(signal?.aborted)throw error;continue}
  }
  candidate=items.find(item=>item.kind==='music-video'&&importArtistMatches(item.artistName,track.artist)&&recordingKey(recordingTitle(item.trackName))===recordingKey(recordingTitle(track.title))&&item.previewUrl);
  if(candidate)break;
 }
 if(!candidate)return null;
 const url=new URL(candidate.previewUrl);
 if(url.protocol!=='https:'||!(url.hostname==='video-ssl.itunes.apple.com'||url.hostname.endsWith('.mzstatic.com')))return null;
 const folder=privateDirectory(join(downloader.directory,'animated',crypto.randomUUID()));
 try{
  // Apple publishes real music-video excerpts. Store only an eight-second silent loop.
  const media=await read(url.href,{max:60*1024*1024,signal});
  const input=join(folder,'source.m4v'),output=join(folder,'cover.mp4');
  writeFileSync(input,media.bytes,{mode:0o600});
  await downloader.execute(downloader.tools.ffmpeg,['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-ss','2','-i',input,'-t','8','-map','0:v:0','-an','-sn','-dn','-map_metadata','-1','-vf','scale=720:960:force_original_aspect_ratio=increase,crop=720:960,setsar=1,fps=24','-c:v','libx264','-preset','fast','-pix_fmt','yuv420p','-crf','24','-movflags','+faststart','-fs',String(MAX_ANIMATED_BYTES),'-y',output],{signal,timeout:60000,env:environment(downloader)});
  const bytes=readFileSync(output);
  if(!bytes.length||bytes.length>MAX_ANIMATED_BYTES)throw Error('Invalid Apple video excerpt');
  return {bytes,kind:'music-video',source:candidate.trackViewUrl||url.href,provenance:'https://itunes.apple.com'};
 }finally{rmSync(folder,{recursive:true,force:true})}
}

export async function prepareAnimatedArtwork(track,options={}){
 try{const apple=await prepareAppleVideoArtwork(track,options);if(apple)return apple}catch(error){if(options.signal?.aborted)throw error;console.log('Apple music-video excerpt unavailable')}
 let original;try{const clip=await prepareMusicVideoArtwork(track,options);if(clip)return clip}catch(error){if(options.signal?.aborted)throw error;original=error;console.log('Music video download failed: '+(error.downloadFailureCode||'VIDEO_PROCESSING_FAILED'))}
 const known=verifiedMusicVideo(track),sources=known?[known]:[];try{sources.push(...await (options.discover||discoverOfficialMusicVideos)(track,options))}catch(error){if(options.signal?.aborted)throw error;original=original||error}
 const seen=new Set();for(const source of sources){if(seen.has(source.url))continue;seen.add(source.url);try{console.log('Trying verified artist-upload music-video source');return await prepareVerifiedMusicVideo(track,source,options)}catch(error){if(options.signal?.aborted)throw error;original=error;console.log('Verified music video unavailable: '+(error.downloadFailureCode||'VIDEO_PROCESSING_FAILED'))}}
 if(original)throw original;return null;
}
