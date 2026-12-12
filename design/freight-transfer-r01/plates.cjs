// Place dimensions on the original camera projection, no redrawing of views.
const fs=require('fs'),path=require('path')
const d=process.argv[2]
const req=require("module").createRequire(path.join(d,'_draw','run.js'))
const {Resvg}=req('@resvg/resvg-js'),sharp=req('sharp')
const ink='#0e1d2b',snow='#f2f6f9',blue='#85dfeb',gold='#ffb655'
let art=''
function t(x,y,s,p=26,c=snow,w=500,align='start',sp=0){art+='<text x="'+x+'" y="'+y+'" text-anchor="'+align+'" font-family="Segoe UI" font-size="'+p+'" fill="'+c+'" font-weight="'+w+'" letter-spacing="'+sp+'">'+s+'</text>'}
function line(x,y,a,b,c=ink,w=3,dash=''){art+='<path d="M'+x+' '+y+' L'+a+' '+b+'" stroke="'+c+'" stroke-width="'+w+'" fill="none" stroke-dasharray="'+dash+'"/>'}
function rect(x,y,w,h,fill){art+='<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" fill="'+fill+'"/>'}
function dot(x,y){art+='<circle cx="'+x+'" cy="'+y+'" r="8" fill="'+gold+'" stroke="'+ink+'" stroke-width="3"/>'}
function badge(x,y,s){let width=s.length*14.7+38;rect(x-width/2,y-23,width,46,ink);t(x,y+9,s,25,snow,650,'middle')}
function dim(x,y,a,b,s,dx=0,dy=0){
 line(x,y,a,b,snow,7);line(x,y,a,b,ink,3)
 for (let p of [[x,y],[a,b]]){line(p[0]-10,p[1]+12,p[0]+10,p[1]-12,snow,8);line(p[0]-10,p[1]+12,p[0]+10,p[1]-12,ink,3)}
 badge((x+a)/2+dx,(y+b)/2+dy,s)
}
function leader(x,y,a,b,s){
 let w=s.length*15+43;let side=a>x?1:-1
 line(x,y,a,b,snow,7);line(x,y,a,b,ink,3)
 dot(x,y);rect(side>0?a:a-w,b-24,w,48,ink)
 t(a+side*18,b+9,s,25,snow,640,side>0?'start':'end')
}
function header(n,title,sub){
 rect(0,0,2240,119,ink)
 t(55,79,'VTX',60,snow,800,'start',5);line(236,28,236,91,gold,3)
 t(277,54,'VADERLAND     /     FREIGHT TRANSFER     +     F01',21,blue,650,'start',3)
 t(275,94,title,36,snow,670)
 t(2187,54,'DESIGN REVIEW     /     R01     /     '+n,22,snow,700,'end',3)
 t(2187,93,sub,24,'#bfccd6',400,'end')
}
function foot(rows){
 rect(0,1519,2240,181,ink)
 rows.forEach(([title,a,b],idx)=>{
 let x=52+idx*731
 if(idx)line(x-29,1554,x-29,1661,'#486074',2)
 t(x,1571,title,22,gold,680,'start',2)
 t(x,1617,a,29,snow,600);t(x,1658,b,25,'#bfd0db',450)
 })
}
function arr(x,y,a,b){let th=Math.atan2(b-y,a-x);line(x,y,a,b,ink,8);line(x,y,a,b,gold,4);for(let f of [-.52,.52])line(a-21*Math.cos(th+f),b-21*Math.sin(th+f),a,b,ink,5)}
async function write(n,file,title,note,rows,fn){
 art='<svg xmlns="http://www.w3.org/2000/svg" width="2240" height="1700">'
 header(n,title,note);foot(rows);art+='<g transform="translate(0 119)">';fn()
 art+='</g></svg>'
 let layer=new Resvg(art,{font:{fontFiles:['C:/Windows/Fonts/segoeui.ttf','C:/Windows/Fonts/segoeuib.ttf']}}).render().asPng()
 await sharp(path.join(d,file+'100.png')).extend({top:119,bottom:181,left:0,right:0,background:ink}).composite([{input:layer}]).png().toFile(path.join(d,n+'-'+file+'.png'))
}
async function build(){
 await write('01','Approach','Phantom arrival','Open transfer deck   /   Plain materials',[
 ['01    ARRIVE','Phantom A10-D in VTOL configuration','5.09 m long   ×   4.86 m span   ×   1.68 m high'],
 ['02    SET DOWN','C06 bulk crate   /   200 kg','0.80 × 0.60 m base. The cable shows clearance.'],
 ['03    WITHDRAW','Reverse out before the bridge moves.','The road passes behind the landing area.']
 ],()=>{
 leader(910,804,510,582,'C06  /  drop point')
 leader(1328,305,1756,184,'Parked bridge')
 leader(1878,1026,1744,1196,'Lower road')
 dim(505,756,1411,915,'21.20 m deck',0,64)
 })
 await write('02','Section','One load through the hill','Section at X = −1.96 m   /   Phantom retained for scale',[
 ['01    PICK UP','Raise the crate 2.40 m above the deck.','The crate clears the guardrail by 1.00 m.'],
 ['02    TRAVERSE','Travel 19.50 m into the hillside.','Only the high bay covers the moving bridge.'],
 ['03    LOWER','Lower 8.85 m to the 1.15 m bed.','The load path is a design sequence only.']
 ],()=>{
 dim(786,448,1557,448,'19.50 m rail travel')
 arr(1555,680,1555,593);arr(1555,593,786,582);arr(786,582,786,861)
 leader(790,881,455,1135,'C06  /  lowering')
 leader(1540,1283,1170,1283,'Rock bearing')
 leader(1483,357,1617,208,'Stayed rail')
 dim(1053,700,1053,1003,'7.60 m',138,0)
 })
 await write('03','Ground','Lower road departure','East portal   /   Service vehicle envelope   /   Plain materials',[
 ['01    VEHICLE GAUGE','8.06 × 3.40 × 2.92 m','Road service dimensions. Illustrative flatbed.'],
 ['02    STRAIGHT CLEARANCE','2.30 m per side   /   2.68 m overhead','Measured between jambs and under the lintel.'],
 ['03    EXIT TURN','12.00 m centre radius   /   30° right','An extra 0.50 m on every side also cleared.']
 ],()=>{
 dim(798,584,1582,638,'8.00 m')
 dim(1653,641,1653,1169,'5.60 m')
 leader(1047,935,610,768,'Service gauge')
 // Plan view at 17 px/m. One 12 m arc, with tangent vehicle rectangles.
 rect(40,1002,624,360,ink)
 t(67,1043,'EXIT   /   PLAN',22,blue,650,'start',2)
 let origin=[275,1177],scale=16.8
 const at=(s,l)=>{let a=Math.min(Math.max(s/12,0),Math.PI/6),k=Math.max(0,s-2*Math.PI);return [origin[0]+scale*((s<0?s:12*Math.sin(a)+k*Math.cos(a))-l*Math.sin(a)),origin[1]+scale*(12*(1-Math.cos(a))+k*Math.sin(a)+l*Math.cos(a))]}
 for(let l of [-4,4,0])for(let i=-11;i<20;i++){if(!l&&i%2)continue;line(...at(i,l),...at(i+1,l),l?snow:blue,l?3:2)}
 for(let s of [-6.8,3.14,13.1]){
 let [x,y]=at(s,0)
 art+='<g transform="translate('+x+' '+y+') rotate('+Math.max(0,Math.min(30,s*180/Math.PI/12))+')"><rect x="-67.7" y="-28.56" width="135.4" height="57.12" fill="'+gold+'" fill-opacity=".19" stroke="'+gold+'" stroke-width="2"/><path d="M24 -28 V28" stroke="'+gold+'" stroke-width="3"/></g>'
 }
 t(70,1327,'R 12.0 m',26,snow,600)
 })
}
build().catch(e=>{console.error(e);process.exit(1)})
