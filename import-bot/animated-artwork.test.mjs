import test from 'node:test';
import assert from 'node:assert/strict';
import {videoCandidates,clipStart,prepareAnimatedArtwork,prepareCoverAnimation} from './animated-artwork.mjs';
import {processJob} from './runner.mjs';
import {mkdtempSync,writeFileSync,readdirSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
const track={title:'Song',artist:'Artist',duration:180,sourceKey:'test:1'};
const candidate={id:'abcdefghijk',title:'Artist - Song (Official Music Video)',channel:'Artist',duration:180};
test('video matching requires exact song and artist, excludes audio/lyrics/live/teaser',()=>{
 const wrong=[{...candidate,title:'Artist - Other (Official Video)'},{...candidate,title:'Other - Song (Official Video)',channel:'Other'},{...candidate,title:'Artist - Song (Official Audio)'},{...candidate,title:'Artist - Song (Official Video Teaser)'},{...candidate,is_live:true}];
 assert.deepEqual(videoCandidates([...wrong,candidate],track),[candidate]);assert.equal(clipStart(180),45);assert.equal(clipStart(30),7);
});
test('bounded silent portrait encoding, validates duration and removes temporary inputs',async()=>{
 const directory=mkdtempSync(join(tmpdir(),'pulse-animation-test-')),calls=[];
 const downloader={directory,proxy:'http://127.0.0.1:1234',tools:{yt:'yt',ffmpeg:'ffmpeg',ffprobe:'ffprobe'},arguments:()=>['--proxy','http://127.0.0.1:1234'],async execute(tool,args,options){calls.push({tool,args,options});if(tool==='yt'&&args.includes('--skip-download'))return {stdout:JSON.stringify({entries:[candidate]})};if(tool==='yt'){writeFileSync(join(options.cwd,'source.mp4'),'video');return {stdout:''}}if(tool==='ffmpeg'){writeFileSync(args.at(-1),'0000ftypclip');return {stdout:''}}return {stdout:JSON.stringify({format:{duration:8},streams:[{codec_type:'video',codec_name:'h264',width:720,height:960}]})}}};
 try{const result=await prepareAnimatedArtwork(track,{downloader});assert.equal(result.source,'https://www.youtube.com/watch?v=abcdefghijk');const command=calls.find(c=>c.tool==='ffmpeg').args;const download=calls.find(c=>c.tool==='yt'&&!c.args.includes('--skip-download')).args;assert(download.includes('--download-sections'));assert(download.includes('*45-53'));assert(download.includes('ffmpeg_o:-fs 20971520'));assert(command.includes('-an'));assert(command.includes('file,pipe'));assert(command.includes('8'));assert(command.includes('libx264'));assert.deepEqual(readdirSync(join(directory,'animated')),[])}finally{rmSync(directory,{recursive:true,force:true})}
});
test('artwork error does not turn successfully uploaded audio into a failed import',async()=>{
 const requests=[];await processJob({id:'job',lease:'lease',source:'source'},{scan:async()=>({tracks:[track]}),download:async()=>({bytes:Buffer.from('ID3'),title:'Song',artist:'Artist'}),artwork:async()=>{throw Error('unavailable')},request:async(path,token,body)=>{requests.push({path,body});return {id:'a'.repeat(64)}}});
 assert.equal(requests.at(-1).body.status,'done');assert.equal(requests.at(-1).body.failed,0);assert.equal(requests.filter(r=>r.path.endsWith('/upload')).length,1);
});
test('artwork uploads separately, scoped to the audio ID returned by the server',async()=>{
 const requests=[];await processJob({id:'job',lease:'lease',source:'source'},{scan:async()=>({tracks:[track]}),download:async()=>({bytes:Buffer.from('ID3'),title:'Song',artist:'Artist'}),artwork:async()=>({bytes:Buffer.from('0000ftyp'),source:'https://www.youtube.com/watch?v=abcdefghijk'}),request:async(path,token,body,headers)=>{requests.push({path,body,headers});return {id:'a'.repeat(64)}}});
 const upload=requests.find(r=>r.path.endsWith('/artwork'));assert.equal(upload.headers['x-track-id'],'a'.repeat(64));assert.equal(upload.headers['content-type'],'video/mp4');assert.equal(requests.at(-1).body.status,'done');
});
test('resumed imports backfill animation without downloading the audio again',async()=>{
 const requests=[];let downloads=0;
 await processJob({id:'job',lease:'lease',source:'source',done:[track.sourceKey],doneTracks:[{sourceId:track.sourceKey,trackId:'a'.repeat(64)}]},{scan:async()=>({tracks:[track]}),download:async()=>{downloads++;throw Error('must not redownload')},artwork:async()=>({bytes:Buffer.from('0000ftyp'),source:'https://www.youtube.com/watch?v=abcdefghijk'}),request:async(path,token,body)=>{requests.push({path,body});return {present:false,writable:true}}});
 assert.equal(downloads,0);assert(requests.some(r=>r.path.endsWith('/artwork')));assert.equal(requests.at(-1).body.status,'done');
});
test('catalog backfill never downloads audio and checkpoints each clip result',async()=>{
 const {processArtworkBackfill}=await import('./runner.mjs');const requests=[];
 const result=await processArtworkBackfill({id:'a'.repeat(64),title:'Song',artist:'Artist',lease:'lease'},{artwork:async track=>({bytes:Buffer.from('0000ftyp'),source:'video'}),request:async(path,token,body)=>{requests.push({path,body});return {ok:true,status:'done'}}});
 assert.equal(result.status,'done');assert.equal(requests.length,2);assert(requests[0].path.endsWith('/upload'));assert(requests[1].path.endsWith('/complete'));assert.equal(requests[1].body.status,'done');assert(requests.every(r=>r.path.includes('/artwork-backfill/')));
});
test('missing clip is terminal unavailable; transient failure is checkpointed for bounded retry',async()=>{
 const {processArtworkBackfill}=await import('./runner.mjs');
 for(const [artwork,status] of [[async()=>null,'unavailable'],[async()=>{throw Error('temporary')},'error']]){let body;await processArtworkBackfill({id:'a'.repeat(64),title:'Song',artist:'Artist',lease:'lease'},{artwork,request:async(path,token,value)=>{assert(path.endsWith('/complete'));body=value;return {ok:true}}});assert.equal(body.status,status)}
});
test('blocked matched video falls back to actual static cover with a periodic seamless zoom',async()=>{
 const directory=mkdtempSync(join(tmpdir(),'pulse-cover-fallback-')),calls=[],image=Buffer.from([255,216,255,224,0,0,0,0]);
 const downloader={directory,proxy:'http://127.0.0.1:1234',tools:{yt:'yt',ffmpeg:'ffmpeg',ffprobe:'ffprobe'},arguments:()=>[],async execute(tool,args,options){calls.push({tool,args});if(tool==='yt')throw Error('Source requires sign in');if(tool==='ffmpeg'){writeFileSync(args.at(-1),'0000ftypclip');return {stdout:''}}return {stdout:JSON.stringify(args.at(-1).endsWith('.jpg')?{streams:[{codec_type:'video',codec_name:'mjpeg',width:1000,height:1000}]}:{format:{duration:8},streams:[{codec_type:'video',codec_name:'h264',width:720,height:960}]})}}};
 try{let reads=0;const result=await prepareCoverAnimation({...track,artwork:'https://image.example/actual.jpg'},{downloader,read:async(url,options)=>{reads++;assert.equal(url,'https://image.example/actual.jpg');assert.equal(options.max,5*1024*1024);return {bytes:image}}});assert.equal(reads,1);assert.equal(result.kind,'cover-animation');assert.equal(result.source,'https://image.example/actual.jpg');const args=calls.find(c=>c.tool==='ffmpeg').args;assert(args.includes('-an'));assert(args.includes('file,pipe'));assert.match(args[args.indexOf('-vf')+1],/cos\(2\*PI\*on\/191\)/);assert(!args.some(arg=>arg.startsWith('https:')));assert.deepEqual(readdirSync(join(directory,'animated')),[])}finally{rmSync(directory,{recursive:true,force:true})}
});
test('missing video and invalid or unavailable images use honest Pulse placeholder animation',async()=>{
 const directory=mkdtempSync(join(tmpdir(),'pulse-cover-placeholder-'));let encodedPlaceholder=false;
 const downloader={directory,proxy:'http://127.0.0.1:1234',tools:{yt:'yt',ffmpeg:'ffmpeg',ffprobe:'ffprobe'},arguments:()=>[],async execute(tool,args){if(tool==='yt')return {stdout:JSON.stringify({entries:[]})};if(tool==='ffmpeg'){encodedPlaceholder=args[args.indexOf('-i')+1].endsWith('placeholder.ppm');writeFileSync(args.at(-1),'0000ftypclip');return {stdout:''}}return {stdout:JSON.stringify({format:{duration:8},streams:[{codec_type:'video',codec_name:'h264',width:720,height:960}]})}}};
 try{const result=await prepareCoverAnimation(track,{downloader,read:async()=>({bytes:Buffer.from('<html>not an image</html>')})});assert(encodedPlaceholder);assert.equal(result.kind,'placeholder-animation');assert.equal(result.source,'pulse:generated-cover')}finally{rmSync(directory,{recursive:true,force:true})}
});

test('production clip-only path never substitutes static motion for missing or blocked videos',async()=>{
 const directory=mkdtempSync(join(tmpdir(),'pulse-strict-video-'));let imageReads=0;const downloader={directory,proxy:'',tools:{yt:'yt'},arguments:()=>[],execute:async()=>({stdout:JSON.stringify({entries:[]})})};
 try{assert.equal(await prepareAnimatedArtwork(track,{downloader,read:async()=>{imageReads++;throw Error('must not read image')}}),null);downloader.execute=async()=>{throw Error('Source requires sign in')};await assert.rejects(prepareAnimatedArtwork(track,{downloader}),/requires sign in/);assert.equal(imageReads,0)}finally{rmSync(directory,{recursive:true,force:true})}
});

test('YouTube browser challenge is distinguished from account login and runtime failure without raw secrets',async()=>{const {downloadFailureCode,downloadFailure}=await import('./downloader.mjs');assert.equal(downloadFailureCode("ERROR: Sign in to confirm you're not a bot"),'PUBLIC_SOURCE_BLOCKED');assert.match(downloadFailure("Sign in to confirm you're not a bot"),/публичную загрузку/);assert.equal(downloadFailureCode('No supported JavaScript runtime could be found'),'JAVASCRIPT_RUNTIME');assert.equal(downloadFailureCode('Login required for private video'),'AUTH_REQUIRED')});
test('blocked YouTube falls back only to a verified official artist upload and native HLS',async()=>{
 const directory=mkdtempSync(join(tmpdir(),'pulse-verified-nico-')),calls=[];
 const downloader={directory,proxy:'',tools:{yt:'yt',ffmpeg:'ffmpeg',ffprobe:'ffprobe'},arguments:()=>[],async execute(tool,args,options){calls.push({tool,args});if(tool==='yt'&&args.includes('--skip-download'))throw Object.assign(Error('Public source blocked'),{downloadFailureCode:'PUBLIC_SOURCE_BLOCKED'});if(tool==='yt'){writeFileSync(join(options.cwd,'source.mp4'),'real video bytes fixture');writeFileSync(join(options.cwd,'source.info.json'),JSON.stringify({id:'sm42070239',uploader_id:'86488427',title:'YOASOBI「アイドル」Official Music Video',availability:'public',duration:225}));return {stdout:''}}if(tool==='ffmpeg'){writeFileSync(args.at(-1),'0000ftypclip');return {stdout:''}}return {stdout:JSON.stringify({format:{duration:8},streams:[{codec_type:'video',codec_name:'h264',width:720,height:960}]})}}};
 try{const result=await prepareAnimatedArtwork({artist:'YOASOBI',title:'アイドル'},{downloader});assert.equal(result.source,'https://www.nicovideo.jp/watch/sm42070239');assert.equal(result.kind,'music-video');assert.equal(result.provenance,'https://originalnews.nico/458123');const download=calls.find(c=>c.tool==='yt'&&!c.args.includes('--skip-download')).args;assert(download.includes('native'));assert(download.includes('60M'));assert(!download.includes('--download-sections'));assert(calls.find(c=>c.tool==='ffmpeg').args.includes('45'))}finally{rmSync(directory,{recursive:true,force:true})}
});
test('verified alternate rejects wrong uploader, edited title, private and live sources',async()=>{const {verifiedMusicVideo,verifiedVideoMetadata}=await import('./animated-artwork.mjs'),source=verifiedMusicVideo({artist:'YOASOBI',title:'アイドル'}),meta={id:'sm42070239',uploader_id:'86488427',title:'YOASOBI「アイドル」Official Music Video',availability:'public',duration:225};assert(verifiedVideoMetadata(meta,source));for(const bad of [{uploader_id:'attacker'},{title:'YOASOBI「Other」Official Music Video'},{availability:'private'},{is_live:true}])assert(!verifiedVideoMetadata({...meta,...bad},source));assert.equal(verifiedMusicVideo({artist:'Other',title:'アイドル'}),undefined);assert.equal(verifiedMusicVideo({artist:'YOASOBI',title:'アイドル remix'}),undefined)});
