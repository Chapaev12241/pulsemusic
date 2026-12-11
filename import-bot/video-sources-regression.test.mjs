import {test} from 'node:test';
import assert from 'node:assert/strict';
import {verifiedVideoMetadata} from './animated-artwork.mjs';
for(const provider of ['vk','rutube'])test(provider+' requires exact uploader, recording and public video',()=>{
 const profile=provider==='vk'?'https://vk.com/artist':'https://rutube.ru/channel/123';
 const source={provider,profile,id:'123',artist:'Artist',title:'Song'};
 const meta={id:'123',uploader_url:profile,title:'Artist - Song',duration:180,availability:'public'};
 assert.equal(verifiedVideoMetadata(meta,source),true);
 assert.equal(verifiedVideoMetadata({...meta,uploader_url:profile+'fake'},source),false);
 assert.equal(verifiedVideoMetadata({...meta,title:'Artist - Other Song'},source),false);
 assert.equal(verifiedVideoMetadata({...meta,availability:'private'},source),false);
});
