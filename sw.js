// No offline caching of private company data.
self.addEventListener('install',e=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil(self.clients.claim()));
self.addEventListener('push',e=>{let d={};try{d=e.data?.json()||{}}catch{}e.waitUntil(self.registration.showNotification(d.title||'VAW BOS reminder',{body:d.body||'Open your team workspace.',icon:'./icon-192.png',badge:'./icon-192.png',tag:String(d.tag||'vaw-reminder'),data:{url:new URL('./',self.location.href).href}}))});
self.addEventListener('notificationclick',e=>{e.notification.close();const url=new URL('./',self.location.href).href;e.waitUntil((async()=>{for(let c of await self.clients.matchAll({type:'window',includeUncontrolled:true}))if(c.url.startsWith(url)){await c.focus();return}await self.clients.openWindow(url)})())});
