import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import {test} from 'node:test';
const api=vm.runInNewContext(readFileSync('worker/track-identity.mjs','utf8')+';({trackIdentity,deduplicateTracks,canonicalizeTrackState,canonicalImportTrack})');
const old={id:'a',artist:'YOASOBI',title:'アイドル',is_public:1,published_at:'2026-01-01'},copy={...old,id:'b',published_at:'2026-02-01'};
test('different audio hashes resolve to one existing recording',async()=>{const env={DB:{prepare:sql=>({bind:()=>({all:async()=>({results:[old]})})})}};assert.equal(await api.canonicalImportTrack(env,'owner',{artist:' YOASOBI ',title:'アイドル'},'different-file-hash'),'a')});
test('old duplicates disappear; history events and playlist order survive',()=>{const result=api.deduplicateTracks([copy,old]);assert.equal(result.tracks.length,1);const s=api.canonicalizeTrackState({liked:['b','a'],history:[{id:'b',at:'1'},{id:'a',at:'2'}],playlists:[{id:'p',tracks:['x','b','a','y'],cover:'keep'}]},result.aliases);assert.equal(JSON.stringify(s.liked),'["a"]');assert.equal(JSON.stringify(s.playlists[0].tracks),'["x","a","y"]');assert.equal(s.history.length,2);assert.equal(s.playlists[0].cover,'keep')});
test('separate artists and recording versions remain separate',()=>{for(const title of ['アイドル (Live)','アイドル Remix','アイドル Instrumental'])assert.notEqual(api.trackIdentity({...old,title}),api.trackIdentity(old));assert.notEqual(api.trackIdentity({...old,artist:'Another artist'}),api.trackIdentity(old))});
test('unknown metadata never groups unrelated uploads',()=>assert.equal(api.trackIdentity({artist:'Моя коллекция',title:'Track'}),null));

test('canonical track keeps the duplicate video and cover without deleting the original',()=>{const result=api.deduplicateTracks([old,{...copy,cover_url:'https://example.com/cover.jpg',animated_artwork_key:'animated-artwork/b/clip.mp4'}]);assert.equal(result.tracks[0].id,'a');assert.equal(result.tracks[0].animated_artwork_key,'animated-artwork/b/clip.mp4');assert.equal(old.animated_artwork_key,undefined)});
