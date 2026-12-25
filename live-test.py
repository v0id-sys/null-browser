"""Disposable Windows Actions runner only. Drive a clean test profile and sample its process tree."""
import os,sys,subprocess,ctypes as C,time,threading,json,urllib.request,tempfile,pathlib
import psutil,websocket
if os.environ.get("GITHUB_ACTIONS")!="true": raise SystemExit("Requires disposable Actions VM")
tmp=tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
root=pathlib.Path(tmp.name)
user=C.windll.user32
H=C.c_void_p
user.FindWindowW.restype=user.FindWindowExW.restype=H
env=dict(os.environ,LOCALAPPDATA=str(root),WEBVIEW2_USER_DATA_FOLDER=str(root/"testdata"),WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="--remote-debugging-port=9222 --remote-debugging-address=127.0.0.1")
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
def evaluate(ws,expression):
    ws.send(json.dumps(dict(id=1,method="Runtime.evaluate",params=dict(expression=expression,returnByValue=True))))
    while True:
        msg=json.loads(ws.recv())
        if msg.get("id")==1:return msg["result"]["result"].get("value")
def connect():
    try:
        port=9222
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list",timeout=1) as res:
            targets=json.load(res)
            if targets and "target" not in seen:
                print("Target types",[x["type"] for x in targets])
                seen.add("target")
            target=next(x for x in targets if x.get("webSocketDebuggerUrl") and x["url"].startswith("http"))
        return websocket.create_connection(target["webSocketDebuggerUrl"],timeout=3,suppress_origin=True)
    except Exception as e:
        if type(e).__name__ not in seen:
            print("Waiting for navigation",type(e).__name__,str(e)[:120],flush=True)
            seen.add(type(e).__name__)
        return None
seen=set()
t=threading.Thread(target=sample,daemon=True);t.start()
try:
    win=H(waitfor(lambda:user.FindWindowW("V0idNativeBrowser",None)))
    print("Window ms",round((now()-start)*1000),flush=True)
    user.MoveWindow(win,0,0,1280,800,True)
    time.sleep(2)
    edit=H(waitfor(lambda:user.FindWindowExW(win,None,"Edit",None)))
    for i,(name,url) in enumerate([("Wikipedia","https://www.wikipedia.org/"),("Google","https://www.google.com/"),("Reddit","https://www.reddit.com/"),("YouTube","https://www.youtube.com/watch?v=aqz-KE-bpKQ")]):
        if i:
            user.PostMessageW(win,0x8002,2,0)
            time.sleep(.65)
        phase=name
        user.SendMessageW(edit,12,0,C.c_wchar_p(url))
        begin=now()
        user.PostMessageW(edit,256,13,0)
        try:
            ws=waitfor(connect,16)
            data=waitfor(lambda:evaluate(ws,"""(()=>{let n=performance.getEntriesByType('navigation')[0];return n?.loadEventEnd?[location.hostname,document.title.slice(0,80),n.responseStatus,Math.round(n.domContentLoadedEventEnd),Math.round(n.loadEventEnd),Math.round(performance.getEntriesByName('first-contentful-paint')[0]?.startTime||0)]:null})()"""),30)
            print(name,"submit-to-observed-load ms",round((now()-begin)*1000),"host/title/status/DOM/load/FCP ms",ascii(data),flush=True)
            if name=="YouTube":
                evaluate(ws,"""(()=>{let v=document.querySelector('video');if(v){v.muted=true;v.play().catch(()=>{});}return !!v})()""")
                for j in range(6):
                    time.sleep(5)
                    print("Video seconds/height/paused/ad/error",ascii(evaluate(ws,"""(()=>{let v=document.querySelector('video');return [v?.currentTime,v?.videoHeight,v?.paused,!!document.querySelector('.ad-showing'),document.querySelector('.ytp-error-content-wrap, .ytp-error, #error-screen')?.innerText?.slice(0,140)]})()""")),flush=True)
            else:time.sleep(4)
            ws.close()
        except Exception as e:
            title=C.create_unicode_buffer(180)
            user.GetWindowTextW(win,title,180)
            print("Incomplete",name,type(e).__name__,str(e)[:120],ascii(title.value),flush=True)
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
