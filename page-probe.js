// Isolated CI benchmark only. Return numeric timing data via the native window title.
if (window === window.top) {
  let attempted = false;
  setInterval(() => {
    const n=performance.getEntriesByType('navigation')[0];
    if (!n || !n.loadEventEnd) return;
    const video=document.querySelector('video');
    if (!attempted && video && location.hostname==='www.youtube.com') {
      attempted=true;
      video.muted=true;
      video.play().catch(()=>{});
    }
    const data=[location.hostname,n.responseStatus,Math.round(n.domContentLoadedEventEnd),Math.round(n.loadEventEnd),Math.round(performance.getEntriesByName('first-contentful-paint')[0]?.startTime||0),video?.currentTime,video?.videoHeight,video?.paused,!!document.querySelector('.ad-showing'),document.querySelector('.ytp-error-content-wrap,.ytp-error,#error-screen')?.innerText?.slice(0,45)];
    const title='TEST'+JSON.stringify(data);
    if(document.title!==title)document.title=title;
  },250);
}
