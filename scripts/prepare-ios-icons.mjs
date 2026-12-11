import {mkdirSync,writeFileSync,copyFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
const source='docs/icons/pulse-1024.png';
const folder='ios/Pulse/Assets.xcassets/AppIcon.appiconset';
mkdirSync(folder,{recursive:true});
execFileSync('sips',['-z','1024','1024',source,'--out',folder+'/AppIcon.png']);
writeFileSync(folder+'/Contents.json',JSON.stringify({images:[{filename:'AppIcon.png',idiom:'universal',platform:'ios',size:'1024x1024'}],info:{author:'xcode',version:1}},null,2));
const macSource='docs/icons/pulse-mac.png';
const mac='ios/Pulse/MacAssets.xcassets/AppIcon.appiconset';
mkdirSync(mac,{recursive:true});
const images=[];
for(const size of [16,32,128,256,512])for(const scale of [1,2]){
 const filename=`icon-${size}-${scale}x.png`;
 execFileSync('sips',['-z',String(size*scale),String(size*scale),macSource,'--out',mac+'/'+filename]);
 images.push({filename,idiom:'mac',size:`${size}x${size}`,scale:`${scale}x`});
}
writeFileSync(mac+'/Contents.json',JSON.stringify({images,info:{author:'xcode',version:1}},null,2));

for(const name of ['Soledago.ttf','Docker One.ttf'])copyFileSync(name,'ios/Pulse/'+name);
copyFileSync('docs/artwork-index.json','ios/Pulse/artwork-index.json');

copyFileSync('docs/icons/pulse-512.png','ios/Pulse/now-playing-fallback.png');

const watch='ios/PulseWatch/Assets.xcassets/AppIcon.appiconset';
mkdirSync(watch,{recursive:true});
const watchImages=[];
for(const [role,subtype,size,scale] of [
 ['notificationCenter','38mm',24,2],['notificationCenter','42mm',27.5,2],
 ['companionSettings',null,29,2],['companionSettings',null,29,3],
 ['appLauncher','38mm',40,2],['appLauncher','40mm',44,2],['appLauncher','41mm',46,2],
 ['appLauncher','44mm',50,2],['appLauncher','45mm',51,2],['appLauncher','49mm',54,2],
 ['quickLook','38mm',86,2],['quickLook','42mm',98,2],['quickLook','44mm',108,2],
 ['quickLook','45mm',117,2],['quickLook','49mm',129,2]
]) {
 const filename=`${role}-${subtype||'settings'}-${scale}x.png`;
 execFileSync('sips',['-z',String(size*scale),String(size*scale),source,'--out',watch+'/'+filename]);
 watchImages.push({filename,idiom:'watch',size:`${size}x${size}`,scale:`${scale}x`,role,...(subtype?{subtype}:{})});
}
copyFileSync(source,watch+'/marketing.png');
watchImages.push({filename:'marketing.png',idiom:'watch-marketing',size:'1024x1024',scale:'1x'});
writeFileSync(watch+'/Contents.json',JSON.stringify({images:watchImages,info:{author:'xcode',version:1}},null,2));

// The Apple build host renders alternate icons from the same geometric Pulse mark.
execFileSync('xcrun', ['swift', 'scripts/render-alternate-icons.swift'], {stdio:'inherit'});
