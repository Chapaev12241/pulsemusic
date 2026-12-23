// Shared by the webhook and runner. Text is interpreted as data, never instructions.
const importAliasGroups=[['Miyagi','мияги','миягги','mijagi'],['Гуф','guf','гуфа'],['Баста','basta','басты'],['kizaru','кизару'],['MORGENSHTERN','моргенштерн','моргенштерна'],['Oxxxymiron','оксимирон','оксимирона','oxxymiron'],['FACE','фейс','фейса'],['Скриптонит','scriptonite','skriptonit','скриптонита']];
export function importArtistKey(value){return String(value||'').normalize('NFKC').toLocaleLowerCase('ru').replaceAll('ё','е').replace(/[\u200b-\u200f\ufeff]/g,'').replace(/[^\p{L}\p{N}]/gu,'')}
function importAliases(value){const key=importArtistKey(value);return importAliasGroups.find(group=>group.some(s=>importArtistKey(s)===key))}
export function importCleanArtist(value){let s=String(value||'').normalize('NFKC').replace(/[\u200b-\u200f\ufeff]/g,'').trim();const explicit=/^\/(?:artist|import|upload)(?:@\w+)?(?:\s+|$)/i.test(s),intent=!explicit&&/^(?:(?:привет|пожалуйста|пж|плиз|please|hey|можешь|можно|давай|нужно|надо|хочу|мне)(?=\s|[,:!])|(?:загрузи(?:ть)?|скачай|скачать|добавь|добавить|залей|залить|импортируй|import|upload|download|add|load)\s|(?:песни|треки|музыку|дискографию)\s|(?:исполнитель|артист|artist)\s*:)/iu.test(s);s=s.replace(/^\/(?:artist|import|upload)(?:@\w+)?(?:\s+|$)/i,'');for(let i=0;intent&&i<24;i++){const before=s;s=s.replace(/^(?:(?:привет|пожалуйста|пж|плиз|please|hey)[,!:\s]+|(?:можешь|можно|давай|нужно|надо|хочу|мне)\s+|(?:загрузи(?:ть)?|скачай|скачать|добавь|добавить|залей|залить|импортируй|import|upload|download|add|load)\s+|(?:все|всю|вся|all)\s+(?=(?:песни|песен|треки|треков|музыку|музыка|альбомы|дискографию|songs|tracks|music)(?:\s|$))|(?:песни|песен|треки|треков|музыку|музыка|альбомы|дискографию|songs|tracks|by)\s+|(?:исполнителя|исполнитель|артиста|артист|группы|группа|artist|band)\s*[:=]?\s+)/iu,'').trim();if(before===s)break;}s=s.replace(/\s+(?:пожалуйста|пж|плиз|please)[.!\s]*$/iu,'').replace(/\s+(?:на|в)\s+(?:сайт|pulse|пульс)(?:\s+пожалуйста)?[.!\s]*$/iu,'').replace(/(?:\s+(?:с|со|из|from)\s+(?:сайта\s+)?)?(?:tunemir(?:\.com)?|(?:one\.)?muzso(?:\.net)?|muzpace(?:\.net)?)\/?\s*$/iu,'').trim();s=s.replace(/^[\s«»"'“”‘’#@:=—–-]+|[\s«»"'“”‘’.,!?;:=—–-]+$/gu,'').trim();if(s.length>120)throw Error('Укажи имя исполнителя короче 120 символов');return importAliases(s)?.[0]||s}
function importTrimURL(value){let s=String(value).replace(/[.,!;"'»”]+$/gu,'');for(const [open,close] of [['(',')'],['[',']'],['{','}']])while(s.endsWith(close)&&s.split(close).length>s.split(open).length)s=s.slice(0,-1);return s}
function importPublicIPv4(host){const p=host.split('.').map(Number);if(p.length!==4||p.some(n=>!Number.isInteger(n)||n<0||n>255))return false;const [a,b,c]=p;return !(a===0||a===10||a===127||a>=224||a===100&&b>=64&&b<=127||a===169&&b===254||a===172&&b>=16&&b<=31||a===192&&(b===168||b===0||b===88&&c===99)||a===198&&(b===18||b===19||b===51&&c===100)||a===203&&b===0&&c===113)}
// This lexical check also runs in the Worker. The runner separately pins DNS and
// checks every redirect and downloader request; a hostname is not proof of DNS safety.
export function importSourceURL(value){
 const source=String(value||'').trim();if(!source||source.length>3000||/[\s\u0000-\u001f\u007f\\]/u.test(source))throw Error('Нужна публичная HTTP(S)-ссылка без пробелов');
 let u;try{u=new URL(/^https?:\/\//i.test(source)?source:'https://'+source)}catch{throw Error('Не удалось прочитать ссылку. Пришли полный адрес https://…')}
 if(!['http:','https:'].includes(u.protocol)||u.username||u.password||u.port||/^(?:https?:\/\/)?[^/?#]*@/i.test(source))throw Error('Нужна публичная HTTP(S)-ссылка без пароля и нестандартного порта');
 let host=u.hostname.toLowerCase().replace(/\.$/,'');
 if(host.startsWith('[')){const ip=host.slice(1,-1);if(!/^[23][a-f0-9]{3}:/i.test(ip)||/^2001:(?:db8|10|20|2)(?::|$)|^2001:(?:0:|:)|^2002:/i.test(ip))throw Error('Локальные и служебные адреса недоступны')}
 else if(/^[\d.]+$/.test(host)){if(!importPublicIPv4(host))throw Error('Локальные и служебные адреса недоступны')}
 else if(!host.includes('.')||/(?:^|\.)(?:localhost|local|localdomain|internal|lan|home|test|invalid|example|onion|arpa)$/i.test(host))throw Error('Нужна ссылка на публичный сайт, не локальный адрес');
 if(host==='muzso.net'||host==='www.muzso.net')host='one.muzso.net';u.hostname=host;u.hash='';return u.href;
}
export function importParse(text){
 text=String(text||'').trim();if(/\b(?!https?:)[a-z][a-z\d+.-]*:\/\//i.test(text))throw Error('Поддерживаются только публичные HTTP(S)-ссылки');
 const urls=[...text.matchAll(/https?:\/\/[^\s<>]+/giu)].map(m=>({raw:importTrimURL(m[0]),index:m.index}));
 const bare=/(?:^|[\s<("'«])((?:(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]*[\p{L}\p{N}])?\.)+[\p{L}]{2,63}(?::\d+)?\/[^\s<>]*|(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\/[^\s<>]*|\[[a-f\d:]+\](?::\d+)?\/[^\s<>]*|(?:localhost|metadata|instance-data)(?::\d+)?\/[^\s<>]*|www\.[^\s<>]+|(?:tunemir\.com|(?:one\.)?muzso\.net|muzpace\.net|open\.spotify\.com|music\.yandex\.(?:ru|com)|(?:music\.|m\.|www\.)?youtube\.com|youtu\.be|soundcloud\.com|on\.soundcloud\.com|[a-z\d-]+\.bandcamp\.com|bandcamp\.com|audius\.co|audiomack\.com|jamendo\.com|mixcloud\.com|archive\.org|vimeo\.com|rutube\.ru|dailymotion\.com|dai\.ly)(?::\d+)?(?:\/[^\s<>]*)?))(?=$|[\s>)"'».,!;])/giu;
 for(const m of text.matchAll(bare)){const index=m.index+m[0].indexOf(m[1]);if(urls.some(u=>index>=u.index&&index<u.index+u.raw.length))continue;urls.push({raw:importTrimURL(m[1]),index})}
 if(urls.length>1)throw Error('Пришли одну ссылку за раз');
 if(!urls.length&&/(?:https?:|https?[/\\]{2}|\S+@\S+\.\S+\/)/i.test(text))throw Error('Не удалось прочитать ссылку. Нужен публичный адрес без логина и пароля');
 let artist=text;if(urls[0]){const link=urls[0];artist=(text.slice(0,link.index)+text.slice(link.index+link.raw.length)).replace(/\[[^\]]*\]\(\s*\)/gu,'').replace(/\(\s*\)|\[\s*\]/gu,'').replace(/\s+(?:с|со|из|from)(?:\s+сайта)?\s*$/iu,'')}
 artist=importCleanArtist(artist);if(artist.startsWith('/'))throw Error('Команды: /artist, /sources, /help, /status, /cancel, /retry');
 const source=importSourceURL(urls[0]?.raw||'https://tunemir.com/'),u=new URL(source),home=['tunemir.com','www.tunemir.com','one.muzso.net','muzpace.net','www.muzpace.net','open.spotify.com','music.yandex.ru','music.yandex.com','youtube.com','www.youtube.com','music.youtube.com','m.youtube.com','soundcloud.com','bandcamp.com'];
 if(home.includes(u.hostname)&&u.pathname==='/'&&!artist)throw Error('Напиши имя исполнителя или пришли ссылку на трек, плейлист или страницу исполнителя');if(!urls.length&&!artist)throw Error('Напиши имя исполнителя или пришли публичную ссылку');return {source,artist};
}
export function importTranslit(s){const map={а:'a',б:'b',в:'v',г:'g',д:'d',е:'e',ё:'e',ж:'zh',з:'z',и:'i',й:'i',к:'k',л:'l',м:'m',н:'n',о:'o',п:'p',р:'r',с:'s',т:'t',у:'u',ф:'f',х:'h',ц:'ts',ч:'ch',ш:'sh',щ:'sch',ъ:'',ы:'y',ь:'',э:'e',ю:'yu',я:'ya'};return importArtistKey(s).replace(/[а-яё]/g,c=>map[c])}
export function importArtistVariants(value){const clean=importCleanArtist(value),group=importAliases(clean)||[clean],variants=[...group];const en="qwertyuiop[]asdfghjkl;'zxcvbnm,.",ru='йцукенгшщзхъфывапролджэячсмитьбю';const lower=clean.toLowerCase();if(/^[a-z\[\];',. ]+$/.test(lower))variants.push([...lower].map(c=>en.includes(c)?ru[en.indexOf(c)]:c).join(''));variants.push(importTranslit(clean));return [...new Set(variants)].filter(Boolean)}
export function importArtistMatches(candidate,query){const q=importArtistVariants(query).flatMap(x=>[importArtistKey(x),importTranslit(x)]);return importArtistVariants(candidate).some(x=>q.includes(importArtistKey(x))||q.includes(importTranslit(x)))}
export function importSelectArtist(candidates,query){const unique=[...new Map(candidates.map(c=>[c.url,c])).values()],exact=unique.filter(c=>importArtistMatches(c.name,query));if(exact.length===1)return exact[0];if(exact.length>1)throw Error('Несколько исполнителей с таким именем. Пришли точную ссылку: '+exact.slice(0,3).map(x=>x.url).join(' '));throw Error('Не удалось точно определить исполнителя «'+query+'». Пришли ссылку на его страницу.')}
export function importMetadata(meta){let artist=String(meta.artist||'').normalize('NFKC').replace(/\s+/g,' ').trim(),title=String(meta.title||'').normalize('NFKC').replace(/\s+/g,' ').trim();const prefix=title.match(/^(.+?)\s+[-–—]\s+(.+)$/);if(prefix&&importArtistMatches(prefix[1],artist))title=prefix[2];const guests=title.match(/(?:^|[\s(\[])(?:featuring|feat\.?|ft\.?|при уч\.?|при участии|совместно с)\s+([^\])]+)/i);const parts=artist.replace(/\s*[(\[]\s*(?:featuring|feat\.?|ft\.?)\s+([^\])]+)[\])]/gi,', $1').replace(/\s+(?:featuring|feat\.?|ft\.?|при участии|совместно с)\s+/gi,', ').split(/\s*(?:,|;|&|\s+x\s+|\s+и\s+)\s*/i).filter(Boolean);if(guests)parts.push(...guests[1].split(/\s*(?:,|&|\s+x\s+|\s+и\s+)\s*/i));const seen=new Set(),names=[];for(const p of parts){const name=importAliases(p)?.[0]||p.trim(),key=importArtistKey(name);if(key&&!seen.has(key)){seen.add(key);names.push(name)}}artist=names.join(', ');if(!artist||!title||/^(?:unknown|без исполнителя|моя коллекция)$/i.test(artist))throw Error('Не определён исполнитель или название трека');return {title:title.slice(0,120),artist:artist.slice(0,80),album:String(meta.album||'').trim().slice(0,120)}}

export function cleanEdition(text){const s=String(text||'').replace(/\buncensored\b|без\s+цензуры/gi,'');return /\b(?:clean(?:\s+version)?|censored|radio\s+(?:edit|version))\b|цензурная\s+версия|без\s+мата|радиоверсия/iu.test(s)}
export function recordingKey(title){return importArtistKey(String(title).replace(/\((?:explicit|uncensored)\)|\[(?:explicit|uncensored)\]/gi,''))}

// A recording provider may only tag the lead artist. Keep the playlist credits.
export function uploadMetadata(track,audio) {
 const result=importMetadata(audio)
 if (!track.artist || !track.title) return result
 const source=importMetadata(track)
 const credited=source.artist.split(', ')
 const tagged=result.artist.split(', ')
 if (credited.length > 1 && tagged.some(a=>credited.some(b=>importArtistMatches(a,b)))) {
   result.artist=source.artist
 }
 return result
}
