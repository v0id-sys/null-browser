"""Disposable Windows Actions runner only. Drive a clean test profile and sample its process tree."""
import os,sys,subprocess,ctypes as C,time,threading,json,urllib.request,tempfile,pathlib
import psutil
if os.environ.get("GITHUB_ACTIONS")!="true": raise SystemExit("Requires disposable Actions VM")
tmp=tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
root=pathlib.Path(tmp.name)
user=C.windll.user32
H=C.c_void_p
user.FindWindowW.restype=user.FindWindowExW.restype=H
env=dict(os.environ,LOCALAPPDATA=str(root),WEBVIEW2_USER_DATA_FOLDER=str(root/"testdata"))
proc=subprocess.Popen([os.path.abspath(sys.argv[1])],env=env)
app=psutil.Process(proc.pid)
now=time.perf_counter
start=now()
phase="Start"
samples=[]
done=threading.Event()
def sample():
    while not done.is_set():
        try:
            group=[app]+app.children(recursive=True)
            rss=private=commit=0
            for p in group:
                try:
                    m=p.memory_info()
                    rss+=m.rss
                    commit+=m.private
                    private+=p.memory_full_info().uss
                except (psutil.NoSuchProcess,psutil.AccessDenied): pass
            samples.append([round(now()-start,3),phase,len(group),rss,private,commit])
        except psutil.NoSuchProcess: break
        done.wait(.25)
def waitfor(fn,timeout=12):
    end=now()+timeout
    while now()<end:
        v=fn()
        if v:return v
        time.sleep(.05)
    raise TimeoutError(phase)
def title():
    buf=C.create_unicode_buffer(300)
    user.GetWindowTextW(win,buf,300)
    return buf.value.split(" — v0id Browser")[0]
def metrics():
    v=title()
    if v.startswith("TEST["):
        return json.loads(v[4:])
t=threading.Thread(target=sample,daemon=True);t.start()
try:
    win=H(waitfor(lambda:user.FindWindowW("V0idNativeBrowser",None)))
    print("Window ms",round((now()-start)*1000),flush=True)
    user.MoveWindow(win,0,0,1280,800,True)
    time.sleep(2)
    edit=H(waitfor(lambda:user.FindWindowExW(win,None,"Edit",None)))
    sites=[("Wikipedia","https://www.wikipedia.org/"),("Google","https://www.google.com/"),("Reddit","https://www.reddit.com/"),("YouTube","https://www.youtube.com/watch?v=aqz-KE-bpKQ")]
    if sys.argv[-1].startswith("http://127.0.0.1:"):
        sites[2]=("Rust","https://rust-lang.org/")
        sites[3]=("Local1080p",sys.argv[-1])
    for i,(name,url) in enumerate(sites):
        if i:
            user.PostMessageW(win,0x8002,2,0)
            time.sleep(.65)
        phase=name
        user.SendMessageW(edit,12,0,C.c_wchar_p(url))
        begin=now()
        user.PostMessageW(edit,256,13,0)
        try:
            waitfor(lambda:title() not in ("","v0id Browser"),25)
            print(name,"first title ms",round((now()-begin)*1000),ascii(title()[:70]),flush=True)
            if sys.argv[-1]=="timing":
                data=waitfor(metrics,30)
                print(name,"observed-load ms",round((now()-begin)*1000),"host/status/DOM/load/FCP ms/video seconds/height/paused/ad/error",ascii(data),flush=True)
            if name in ("YouTube","Local1080p"):
                for j in range(4 if name=="Local1080p" else 6):
                    time.sleep(5)
                    if len(sys.argv)>2:print("Video seconds",ascii(metrics()),flush=True)
                    if j==0:first=metrics()
                if name=="Local1080p":
                    last=metrics()
                    if not first or not last or last[0]<17 or last[5] or last[2]:raise RuntimeError("No sustained playback")
                    dt=(last[8]-first[8])/1000
                    if dt<=0:raise RuntimeError("No display callbacks")
                    rate=(last[6]-first[6])/dt
                    refresh=(last[7]-first[7])/dt
                    goal=min(float(os.environ["SOURCE_FPS"]),refresh)
                    print("Playback compositor FPS %.2f, display callback Hz %.2f, goal %.2f, dropped %d of %d"%(rate,refresh,goal,last[4],last[3]),flush=True)
                    if rate<goal*.95:print("::warning::Playback below 95% of measured target")
            else:time.sleep(4)
        except Exception as e:
            if name=="Local1080p": raise
            buf=C.create_unicode_buffer(180)
            user.GetWindowTextW(win,buf,180)
            print("Incomplete",name,type(e).__name__,str(e)[:120],ascii(buf.value),flush=True)
finally:
    done.set();t.join()
    user.PostMessageW(H(user.FindWindowW("V0idNativeBrowser",None)),16,0,0)
    try:proc.wait(5)
    except subprocess.TimeoutExpired:proc.kill()
    for p in dict.fromkeys(r[1] for r in samples):
        rows=[r for r in samples if r[1]==p]
        print(p,len(rows),"peak MB summed working / private resident / private committed",*[round(max(r[k] for r in rows)/1e6,1) for k in [3,4,5]],flush=True)
    print("Samples >= 1000 MB summed working",sum(r[3]>=10**9 for r in samples),"private resident",sum(r[4]>=10**9 for r in samples))
    pathlib.Path("memory.json").write_text(json.dumps(samples))
