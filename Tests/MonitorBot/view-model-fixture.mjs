import http from 'node:http';
import {once} from 'node:events';
import {spawn} from 'node:child_process';
import assert from 'node:assert/strict';
let calls=0;
const server=http.createServer((req,res)=>{
 if(++calls===1){res.writeHead(200,{'Content-Type':'application/json'});res.end(JSON.stringify({summaryStatus:'ok',systems:[]}));}
 else{res.writeHead(500);res.end('{}');}
}).listen(0,'127.0.0.1');
await once(server,'listening');
try{
 const child=spawn(process.argv[2],['http://127.0.0.1:'+server.address().port+'/'],{stdio:'inherit'});
 const [code]=await once(child,'exit');assert.equal(code,0);assert.equal(calls,3);
}finally{server.closeAllConnections();server.close();}
