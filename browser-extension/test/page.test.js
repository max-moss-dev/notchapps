// Fake YouTube pages around page.js: what it reports during an ad, on Shorts, and while the player is missing.
const fs=require('fs'),assert=require('assert');
const src=fs.readFileSync(require('path').join(__dirname, '../chromium/page.js'),'utf8');
function report(env){
  const posted=[];let onMessage=null;
  const document={title:env.title||'YouTube',visibilityState:'visible',activeElement:null,body:null,
    getElementById:id=>(env.byId||{})[id]||null,querySelector:sel=>env.query?env.query(sel):null,querySelectorAll:()=>env.all||[],addEventListener(){}};
  const window={addEventListener:(t,f)=>{if(t==='message')onMessage=f},postMessage:m=>posted.push(m)};window.top=window;
  const ctx={window,document,location:env.location,navigator:{mediaSession:{metadata:null,setActionHandler(){}}},sessionStorage:{getItem:()=>null,setItem(){},removeItem(){}},
    setInterval:()=>0,clearInterval(){},setTimeout:()=>0,MutationObserver:class{observe(){}},innerWidth:1000,innerHeight:800,devicePixelRatio:2};
  new Function(...Object.keys(ctx),src)(...Object.values(ctx));
  onMessage({source:window,data:{__notchapps:'cmd',action:'resend'}});
  return posted.filter(m=>m.__notchapps==='state').map(m=>m.state).pop();
}
const player=o=>({classList:{contains:c=>(o.classes||[]).includes(c)},querySelector:()=>null,closest:()=>null,
  getVideoData:()=>o.data||{},getPlayerState:()=>o.state??1,getDuration:()=>100,getCurrentTime:()=>5,getPlayerResponse:()=>o.response||null});
const watch={hostname:'www.youtube.com',pathname:'/watch',search:'?v=VID1',href:'https://www.youtube.com/watch?v=VID1'};
const resp=(id,title)=>({videoDetails:{videoId:id,title,author:'Chan'}});

// 1. Preroll ad: the player describes the ad, its response the video. The video shows at once, as playing.
let s=report({location:watch,all:[player({classes:['ad-showing'],data:{video_id:'AD9',title:'Buy stuff'},response:resp('VID1','Real video'),state:1})]});
assert(s&&s.title==='Real video'&&s.playing&&s.duration===null,'ad: '+JSON.stringify(s));
// 2. Ad not flagged by the page, player says ad id, response says video: still the video.
s=report({location:watch,all:[player({data:{video_id:'AD9',title:'Buy stuff'},response:resp('VID1','Real video')})]});
assert(s.title==='Real video');
// 3. Ad, no player response: the watch page names the video.
const flexy={getAttribute:()=> 'VID1'},h1={textContent:' Page title '};
s=report({location:watch,all:[player({classes:['ad-showing'],data:{video_id:'AD9',title:'Buy stuff'}})],query:sel=>sel==='ytd-watch-flexy'?flexy:sel==='ytd-watch-metadata h1'?h1:null});
assert(s.title==='Page title'&&s.playing,'page words: '+JSON.stringify(s));
// 4. Same but the page is still on the last video: nothing is sent (undefined), never the ad.
s=report({location:watch,all:[player({classes:['ad-showing'],data:{video_id:'AD9',title:'Buy stuff'}})],query:sel=>sel==='ytd-watch-flexy'?{getAttribute:()=> 'OLD'}:null});
assert(s===undefined,'stale: '+JSON.stringify(s));
// 5. Watch page, player not there yet: nothing sent (the row stays), not "gone".
s=report({location:watch,all:[]});assert(s===undefined);
// 6. Normal video.
s=report({location:watch,all:[player({data:{video_id:'VID1',title:'Real video',author:'Chan'},response:resp('VID1','Real video'),state:2})]});
assert(s.title==='Real video'&&s.playing===false&&s.duration===100&&s.artist==='Chan');
// 7. Shorts: player by id, then the per-short player, then no player API data but the page title.
const shorts={hostname:'www.youtube.com',pathname:'/shorts/SH1',search:'',href:'https://www.youtube.com/shorts/SH1'};
s=report({location:shorts,byId:{'shorts-player':player({data:{video_id:'SH1',title:'Short one',author:'Me'}})}});
assert(s.title==='Short one'&&s.playing&&s.canNext===false,'shorts: '+JSON.stringify(s));
s=report({location:shorts,query:sel=>sel.includes('.html5-video-player')?player({data:{video_id:'SH1',title:'Short one'}}):null});
assert(s&&s.title==='Short one');
s=report({location:shorts,title:'Funny cat - YouTube',byId:{'shorts-player':player({data:{}})}});
assert(s&&s.title==='Funny cat','shorts title: '+JSON.stringify(s));
// 8. Shorts, the player still on the previous short: the page names the new one.
s=report({location:shorts,title:'Next short - YouTube',byId:{'shorts-player':player({data:{video_id:'SH0',title:'Old short'}})}});
assert(s&&s.title==='Next short','shorts next: '+JSON.stringify(s));
// 9. YouTube Music ad while browsing: the queue's selected song, never the ad.
const music={hostname:'music.youtube.com',pathname:'/browse/x',search:'',href:'https://music.youtube.com/browse/x'};
const item={querySelector:sel=>sel==='.song-title'?{textContent:'Song A'}:sel==='.byline'?{textContent:'Artist A'}:null};
s=report({location:music,byId:{movie_player:player({classes:['ad-showing'],data:{video_id:'AD9',title:'Ad'}})},query:sel=>sel.startsWith('ytmusic-player-queue-item')?item:null});
assert(s&&s.title==='Song A'&&s.artist==='Artist A'&&s.playing,'music ad: '+JSON.stringify(s));
// 10. Music ad, nothing known: nothing sent.
s=report({location:music,byId:{movie_player:player({classes:['ad-showing'],data:{video_id:'AD9',title:'Ad'}})}});
assert(s===undefined);
// 11. Music song.
s=report({location:music,byId:{movie_player:player({data:{video_id:'S1',title:'Song A',author:'Artist A'},response:resp('S1','Song A')})}});
assert(s.title==='Song A'&&s.canPrevious);
// 12. Home page, no player: gone.
s=report({location:{hostname:'www.youtube.com',pathname:'/',search:'',href:'https://www.youtube.com/'},all:[]});assert(s===null);
console.log('12 cases ok');
