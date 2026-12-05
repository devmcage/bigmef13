import {randomBytes, timingSafeEqual} from 'node:crypto';
import {discoverFrames} from './frame_discovery.mjs';

export function frameApi(client, {port=8787, discover=discoverFrames}={}) {
  const token=randomBytes(32).toString('hex'); let busy=false;
  return async (req,res) => {
    const url=new URL(req.url,'http://127.0.0.1');
    if (!url.pathname.startsWith('/api/frame/')) return false;
    const send=(status,value)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});res.end(JSON.stringify(value));};
    try {
      // Loopback binding plus Host/Origin checks prevent DNS rebinding and
      // unrelated websites from using this bridge to control LAN devices.
      const hosts=[`127.0.0.1:${port}`,`localhost:${port}`];
      if (!hosts.includes(req.headers.host)) throw Error('Invalid local host.');
      if (req.headers.origin && !hosts.map(h=>'http://'+h).includes(req.headers.origin)) throw Error('Foreign origin refused.');
      if (req.headers['sec-fetch-site']==='cross-site') throw Error('Cross-site request refused.');
      if (req.method==='GET' && url.pathname==='/api/frame/status') {send(200,{token,device:client.device,cipherReady:!!client.cipher});return true;}
      const supplied=String(req.headers['x-bigme-token']??'');
      if (supplied.length!==token.length || !timingSafeEqual(Buffer.from(supplied),Buffer.from(token)) || req.method!=='POST' || !String(req.headers['content-type']).startsWith('application/json')) throw Error('Invalid local request.');
      if (busy) {send(409,{error:'Another frame operation is running.'});return true;}
      busy=true;
      try {
        const chunks=[];let size=0;
        for await (const chunk of req) {size+=chunk.length;if(size>9_000_000) throw Error('Request too large.');chunks.push(chunk);}
        const body=JSON.parse(Buffer.concat(chunks).toString());
        let value;
        switch(url.pathname) {
          case '/api/frame/discover':value=await discover(client,{hint:body.hint});break;
          case '/api/frame/connect':value=await client.connect(body.host);break;
          case '/api/frame/list':value=await client.list(body.dir??'');break;
          case '/api/frame/config':value=await client.config();break;
          case '/api/frame/inventory':value=await client.inventory();break;
          case '/api/frame/folder':if(body.confirm!==true)throw Error('Folder confirmation required.');value=await client.manageFolder(body.action,body.name,body.newName,body.expectedPaths);break;
          case '/api/frame/playlist':value=await client.playlist();break;
          case '/api/frame/save-playlist':if(body.confirm!==true)throw Error('Playlist confirmation required.');value=await client.savePlaylist(body.paths,body.interval,body.shuffle,{playing:body.playing,expectedPaths:body.expectedPaths});break;
          case '/api/frame/move':if(body.confirm!==true)throw Error('Move confirmation required.');value=await client.move(body.paths,body.destination);break;
          case '/api/frame/image':value=await client.image(body.path,body.thumbnail===true);break;
          case '/api/frame/upload':if(body.confirm!==true)throw Error('Upload confirmation required.');value=await client.upload(Buffer.from(body.bytes??'','base64'),{copy:body.copy===true,processed:body.processed===true,original:body.original==null?null:Buffer.from(body.original,'base64'),thumbnail:body.thumbnail==null?null:Buffer.from(body.thumbnail,'base64')});break;
          case '/api/frame/static':if(body.confirm!==true)throw Error('Frame mode confirmation required.');value=await client.staticImage(body.path);break;
          case '/api/frame/delete':if(body.confirm!==true)throw Error('Deletion confirmation required.');value=await client.remove(body.paths);break;
          case '/api/frame/start':if(body.confirm!==true)throw Error('Slideshow confirmation required.');value=await client.slideshow(body.paths,body.interval,body.shuffle);break;
          case '/api/frame/stop':if(body.confirm!==true)throw Error('Slideshow confirmation required.');value=await client.stop();break;
          default:send(404,{error:'Unknown frame operation.'});return true;
        }
        send(200,{result:value});
      } finally {busy=false;}
    } catch (e) {send(400,{error:e.message?.slice(0,400)??'Frame operation failed.'});}
    return true;
  };
}
