# A local silent, synthetic 1080p stream tests actual decoding without a third-party login.
import os,ctypes as C
import functools,http.server,pathlib,threading,subprocess,tempfile,imageio_ffmpeg,sys
user=C.windll.user32
user.GetDC.restype=C.c_void_p
dc=C.c_void_p(user.GetDC(None))
hz=C.windll.gdi32.GetDeviceCaps(dc,116)
user.ReleaseDC(None,dc)
fps=int(os.environ.get("TEST_FPS","0")) or (hz if 23<=hz<=240 else 60)
print("Display Hz",hz,"source FPS",fps,flush=True)
os.environ["SOURCE_FPS"]=str(fps)
with tempfile.TemporaryDirectory() as tmp:
    path=pathlib.Path(tmp)
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-loglevel","error","-f","lavfi","-i",f"testsrc2=size=1920x1080:rate={fps}","-t","26","-an","-c:v","libx264","-preset","ultrafast","-crf","22","-movflags","+faststart",str(path/"test.mp4")],check=True)
    (path/"index.html").write_text("""<!doctype html><title>Video test</title><style>body{margin:0;background:black}video{width:100%;height:100vh}</style>
<video autoplay muted playsinline src="test.mp4"></video><script>
const v=document.querySelector('video');
let vsync=0,frames=0,first,elapsed=0;
function tick(t){if(first===undefined)first=t;else vsync++;elapsed=t-first;requestAnimationFrame(tick)}
requestAnimationFrame(tick);
function present(t,m){frames=m.presentedFrames;v.requestVideoFrameCallback(present)}
v.requestVideoFrameCallback(present);
v.muted=true;v.play().catch(()=>{});
setInterval(()=>{const q=v.getVideoPlaybackQuality();document.title='TEST'+JSON.stringify([v.currentTime,v.videoHeight,v.paused,q.totalVideoFrames,q.droppedVideoFrames,v.error?.code,frames,vsync,elapsed]);},250);
</script>""")
    server=http.server.ThreadingHTTPServer(("127.0.0.1",0),functools.partial(http.server.SimpleHTTPRequestHandler,directory=tmp))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    sys.argv.append("http://127.0.0.1:%d/"%server.server_port)
    import importlib
    importlib.import_module("live-test")
    server.shutdown()
