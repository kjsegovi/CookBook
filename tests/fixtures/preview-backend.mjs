// Synthetic local UI fixture only. No production data or credentials enter it.
import { createServer } from 'node:http';
import { fixture, householdId } from './backend.mjs';
import { initialState, blankRecipe, parseIngredient } from '../../supabase/functions/_shared/domain.ts';
import { applyCommand } from '../../supabase/functions/_shared/commands.ts';
import { sampleFoodServices } from './health-log.mjs';
globalThis.fetch=sampleFoodServices();
const f=fixture('owner',['http://127.0.0.1:4173'],[],{claudeKey:'local-preview'});
f.photoBase='http://127.0.0.1:54321/storage/';
const saveDelay=Math.max(0,Number(process.env.COOKBOOK_TEST_SAVE_DELAY_MS)||0), readDelay=Math.max(0,Number(process.env.COOKBOOK_TEST_READ_DELAY_MS)||0);
const requests=[];
// Valid 1x1 PNGs also exercise legacy photos that have no separate thumbnail.
const pixel=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lS8AAAAASUVORK5CYII=','base64');
let state=initialState();
for(let index=0;index<54;index++){
    const key=householdId+'/'+crypto.randomUUID()+'.png'; f.photos.set(key,pixel);
    const recipe={...blankRecipe(),id:index===0?'lemon-rice':'recipe-'+index,title:index===0?'[Sample] Lemon rice bowl':'[Sample] Recipe '+String(index+1).padStart(2,'0'),servings:4,image:'photo:'+key,ingredients:[parseIngredient('400 g rice'),parseIngredient('1 lemon')],steps:['Rinse the rice.','Cook, then finish with lemon.'],createdAt:new Date(Date.now()-index*1000).toISOString()};
    state=applyCommand(state,'recipe.save',recipe,crypto.randomUUID());
}
state=applyCommand(state,'pantry.save',{name:'rice',amount:300,unit:'g'},crypto.randomUUID());
state=applyCommand(state,'shopping.save',{name:'[Sample] Rice',amount:200,unit:'g',group:'Ingredients'},crypto.randomUUID());
state=applyCommand(state,'shopping.save',{name:'[Sample] Lemons',amount:2,unit:'',group:'Produce'},crypto.randomUUID());
// COOKBOOK_FIXTURE_MEALS=1 adds varied dishes with calories, for looking at the meal planner.
if(process.env.COOKBOOK_FIXTURE_MEALS)for(const [title,category,servings,calories,protein,carbs,fat,fiber,sodium,lines,favorite,cooked] of [
    ['Chicken tikka bowls','Entrées',4,640,48,62,20,8,780,['600 g chicken breast','300 g rice','200 g yogurt'],true,true],
    ['Turkey chili','Entrées',6,560,42,48,18,14,820,['500 g ground turkey','2 cans kidney beans','1 can tomatoes'],true,true],
    ['Salmon with green beans','Entrées',2,590,41,28,32,7,460,['2 salmon fillets','250 g green beans'],false,true],
    ['Mushroom risotto','Entrées',4,620,16,88,20,4,910,['300 g arborio rice','300 g mushrooms','60 g parmesan'],false,false],
    ['Beef and broccoli','Entrées',2,610,44,52,24,6,1480,['400 g beef sirloin','1 head broccoli','3 tbsp soy sauce'],false,true],
    ['Lentil curry','Entrées',4,520,24,72,14,18,540,['300 g red lentils','1 can coconut milk'],true,false],
    ['Shrimp tacos','Entrées',2,480,34,46,18,7,760,['300 g shrimp','6 corn tortillas'],false,false],
    ['Sheet pan gnocchi','Entrées',2,680,19,92,24,6,980,['500 g gnocchi','200 g cherry tomatoes'],false,false],
    ['Greek chicken salad','Salads',2,470,40,18,26,6,720,['300 g chicken breast','1 cucumber','100 g feta'],false,true],
    ['Tomato lentil soup','Soups',4,390,20,52,10,15,610,['250 g red lentils','2 cans tomatoes'],false,false],
    ['Overnight oats','Breakfast',2,430,21,58,12,9,140,['100 g oats','250 ml milk'],true,true],
    ['Spinach egg scramble','Breakfast',2,380,27,12,24,3,520,['5 eggs','100 g spinach'],false,true],
]){
    const recipe={...blankRecipe(),id:title.toLowerCase().replaceAll(' ','-'),title,servings,favorite,wantToTry:!cooked,categories:[category],category,rating:cooked?4:0,ingredients:lines.map(parseIngredient),steps:['Prepare everything.','Cook until done.'],nutrition:{calories,protein,carbs,fat,fiber,sodium}};
    state=applyCommand(state,'recipe.save',recipe,crypto.randomUUID());
    if(cooked){const past=new Date(Date.now()-24*86400000).toISOString();state=applyCommand({...state,settings:{...state.settings,autoLeftovers:false}},'cook',{recipeId:recipe.id,cookServings:servings,eatServings:servings,usage:[]},crypto.randomUUID(),past);}
}
f.seed(state);
const userFor=id=>({id,aud:'authenticated',role:'authenticated',email:id==='user'?'qa@example.test':'qa2@example.test',email_confirmed_at:new Date().toISOString(),app_metadata:{provider:'email',providers:['email']},user_metadata:{display_name:id==='user'?'Local QA':'Second account'},created_at:new Date().toISOString()});
const jwtFor=id=>Buffer.from(JSON.stringify({alg:'HS256',typ:'JWT'})).toString('base64url')+'.'+Buffer.from(JSON.stringify({sub:id,exp:Math.floor(Date.now()/1000)+3600,role:'authenticated',aud:'authenticated'})).toString('base64url')+'.local-test-signature';
function accountFor(token){try{if(!token?.endsWith('.local-test-signature'))return null;const id=JSON.parse(Buffer.from(token.split('.')[1],'base64url')).sub;return['user','second'].includes(id)?id:null;}catch{return null;}}
const server=createServer(async(req,res)=>{
    const start=performance.now(), origin=req.headers.origin, url=new URL(req.url,'http://127.0.0.1:54321');
    // Native clients (the apps' contract test, Shortcuts) send no Origin; any other website is refused.
    if(origin&&origin!=='http://127.0.0.1:4173'){res.writeHead(403);res.end();return;}
    const headers={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':req.headers['access-control-request-headers']||'authorization,apikey,content-type,x-household-id,x-client-info,x-supabase-api-version,x-region','Access-Control-Allow-Methods':'GET,POST,PUT,OPTIONS','Access-Control-Max-Age':'3600','Content-Type':'application/json'};
    if(!origin)delete headers['Access-Control-Allow-Origin'];
    if(req.method==='OPTIONS'){res.writeHead(204,headers);res.end();return;}
    // An app closed in the middle of a request must not stop the server.
    const chunks=[];try{for await(const chunk of req)chunks.push(chunk);}catch{return;}const bytes=Buffer.concat(chunks);
    let status=200,data;
    const account=accountFor(req.headers.authorization?.replace(/^Bearer /,''));
    const done=(code,body,extra={})=>{
        const output=body===undefined?'':typeof body==='string'?body:JSON.stringify(body);
        requests.push({method:req.method,path:url.pathname,status:code,durationMs:Math.round(performance.now()-start),responseBytes:Buffer.byteLength(output)});
        res.writeHead(code,{...headers,...extra});res.end(output);
    };
    if(url.pathname==='/auth/v1/token'){
        const input=JSON.parse(bytes.toString()||'{}');
        const id=input.email==='qa@example.test'?'user':input.email==='qa2@example.test'?'second':input.refresh_token?.startsWith('local-refresh:')?input.refresh_token.split(':')[1]:null;
        if(id&&['user','second'].includes(id)&&(input.password==='local-qa-password'||input.refresh_token))data={access_token:jwtFor(id),token_type:'bearer',expires_in:3600,refresh_token:'local-refresh:'+id,user:userFor(id)};
        else{status=400;data={error_code:'invalid_credentials',msg:'Invalid login credentials'};}
    }else if(url.pathname==='/auth/v1/user'){if(account)data=userFor(account);else{status=401;data={msg:'Sign in'};}}
    else if(url.pathname==='/auth/v1/logout'){status=204;}
    else if(url.pathname==='/auth/v1/recover')data={};
    else if(url.pathname.startsWith('/auth/v1/oauth/authorizations/')){
        // A made-up app asking to connect, for looking at the consent page.
        if(!account)return done(401,{msg:'Sign in'});
        data=url.pathname.endsWith('/consent')?{redirect_url:'http://127.0.0.1:4173/'}:{authorization_id:'sample',redirect_uri:'https://claude.ai/api/mcp/auth_callback',client:{id:'sample',name:'Claude',uri:'https://claude.ai',logo_uri:''},user:{id:account,email:'qa@example.test'},scope:'email'};
    }
    else if(url.pathname.startsWith('/rest/v1/rpc/')){
        if(!account)return done(403,{code:'42501',message:'Sign in first.'});
        const name=url.pathname.split('/').at(-1), input=JSON.parse(bytes.toString()||'{}');
        if(name==='read_cookbook'&&readDelay)await new Promise(resolve=>setTimeout(resolve,readDelay));
        if(name==='set_cookbook_flag'&&saveDelay)await new Promise(resolve=>setTimeout(resolve,saveDelay));
        if(name==='cookbook_info')data={householdId,revision:f.row.revision};
        else if(f.health.person[name]){const result=f.health.person[name](account,input);data=result.error??result.data;status=result.error?400:200;}
        else if(['read_cookbook','set_cookbook_flag'].includes(name)){
            const result=await f.admin.rpc(name,input);data=result.error??result.data;status=result.error?result.status??400:200;
        }else{status=404;data={code:'PGRST202',message:'Not found'};}
    }else if(url.pathname.startsWith('/functions/v1/cookbook/')){
        if(url.pathname.endsWith('/command')&&saveDelay)await new Promise(resolve=>setTimeout(resolve,saveDelay));
        const inputHeaders=new Headers(req.headers);if(account)inputHeaders.set('authorization',account==='second'?'Bearer valid-second':'Bearer valid');
        const result=await f.handler(new Request(url,{method:req.method,headers:inputHeaders,body:['GET','HEAD'].includes(req.method)?undefined:bytes}));
        const output=Buffer.from(await result.arrayBuffer());
        requests.push({method:req.method,path:url.pathname,status:result.status,durationMs:Math.round(performance.now()-start),responseBytes:output.length});
        res.writeHead(result.status,Object.fromEntries(result.headers));res.end(output);return;
    }else if(url.pathname==='/__test/stats')data={requests,calls:f.calls,revision:f.row.revision,recipeCount:f.row.state.recipes.length,photoCount:f.photos.size};
    else if(url.pathname.startsWith('/storage/')){
        const key=decodeURIComponent(url.pathname.slice(9)), photo=f.photos.get(key);
        if(!photo){res.writeHead(404);res.end();return;}
        res.writeHead(200,{'Content-Type':key.endsWith('.webp')?'image/webp':key.endsWith('.png')?'image/png':'image/jpeg','Cache-Control':'public, max-age=3600','Access-Control-Allow-Origin':'*'});res.end(photo);return;
    }else{status=404;data={error:'Not found'};}
    done(status,data);
});
// COOKBOOK_FIXTURE_PORT=0 picks a free port (tests); the printed address is the one to use.
server.listen(Number(process.env.COOKBOOK_FIXTURE_PORT??54321),'127.0.0.1',()=>console.log('Local UI fixture: http://127.0.0.1:'+server.address().port+' (two synthetic accounts, one shared cookbook)'));
