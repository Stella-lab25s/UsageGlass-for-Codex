#!/usr/bin/env python3
"""Read only account metadata/limits via the official local Codex app-server. Never reads auth.json."""
import json, os, selectors, shutil, subprocess, sys, time, tempfile

def normalize(account, result):
    limits = result.get("rateLimitsByLimitId") or {}
    bucket = limits.get("codex") or result.get("rateLimits") or {}
    epoch = 978307200
    windows = [bucket.get(k) for k in ("primary", "secondary") if isinstance(bucket.get(k), dict)]
    def quota(duration, title):
        window = next((w for w in windows if w.get("windowDurationMins") == duration), {})
        used = window.get("usedPercent")
        reset = window.get("resetsAt")
        return {"name": title, "remaining": max(0, min(100, 100-used)) if isinstance(used, (int, float)) else None,
                "reset": reset-epoch if reset else None, "note": "未返回此周期额度" if used is None else "", "windowMinutes": duration}
    credits = bucket.get("credits") or {}
    balance = credits.get("balance")
    resets = result.get("rateLimitResetCredits")
    reset_data = None
    if isinstance(resets, dict):
        count = resets.get("availableCount")
        reset_data = {"availableCount": count if isinstance(count, int) and count >= 0 else None,
                      "credits": None if resets.get("credits") is None else [
                          {"id": c["id"], "title": c.get("title") or "Usage limit reset", "expiresAt": c["expiresAt"]-epoch if c.get("expiresAt") else None,
                           "status": c.get("status", "unknown"), "description": c.get("description")}
                          for c in resets.get("credits", []) if isinstance(c, dict) and isinstance(c.get("id"), str)]}
    return {"resetCredits": reset_data, "tier": account.get("planType") or "未知", "updated": time.time()-epoch,
            "credits": str(balance) if balance is not None else None,
            "quotas": [quota(300, "5 小时"), quota(10080, "本周")]}

def activity():
    import datetime, pathlib
    days = {}
    seen = set()
    for folder in ("sessions", "archived_sessions"):
        for path in (pathlib.Path.home()/".codex"/folder).rglob("rollout-*.jsonl"):
            if path.is_symlink(): continue
            prev = 0
            with path.open("rb") as stream:
                for line in stream:
                    if b'"token_count"' not in line[:400]: continue
                    try:
                        event=json.loads(line)
                        payload=event["payload"]
                        if event["type"]!="event_msg" or payload.get("type")!="token_count": continue
                        info=payload.get("info") or {}
                        total=int(info["total_token_usage"]["total_tokens"])
                        diff=total-prev
                        prev=total
                        key=(event["timestamp"],total)
                        if diff<=0 or key in seen: continue
                        seen.add(key)
                        date=datetime.datetime.fromisoformat(key[0].replace("Z","+00:00")).astimezone().date().isoformat()
                        days[date]=days.get(date,0)+diff
                    except (KeyError,TypeError,ValueError,AttributeError): continue
    return days

def fetch(binary, reset_credit=None, idempotency_key=None):
    diagnostics = tempfile.TemporaryFile()
    proc = subprocess.Popen([binary,"app-server"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=diagnostics)
    selector = selectors.DefaultSelector(); selector.register(proc.stdout, selectors.EVENT_READ)
    pending=b""; request_id=0
    def send(method,params=None, notification=False):
        nonlocal request_id, pending
        request_id+=1; rid=request_id
        msg={"method":method}
        if params is not None: msg["params"]=params
        if not notification: msg["id"]=rid
        proc.stdin.write((json.dumps(msg)+"\n").encode()); proc.stdin.flush()
        if notification: return
        deadline=time.monotonic()+20
        while time.monotonic()<deadline:
            while b"\n" in pending:
                line,pending=pending.split(b"\n",1)
                try: reply=json.loads(line)
                except ValueError: continue
                if reply.get("id")==rid:
                    if "error" in reply: raise RuntimeError(reply["error"].get("message","接口错误"))
                    return reply.get("result",{})
            if selector.select(timeout=0.5):
                chunk=os.read(proc.stdout.fileno(),65536)
                if not chunk:
                    diagnostics.seek(0)
                    reason = diagnostics.read().decode(errors="replace")
                    if "sqlite state runtime" in reason or "Operation not permitted" in reason:
                        raise RuntimeError("Codex 本地状态目录不可写，请从本机终端或 Finder 运行应用后重试")
                    raise RuntimeError("Codex 服务已退出，请检查 CLI 登录和配置")
                pending+=chunk
        raise RuntimeError("账户同步超时，请检查网络与登录状态")
    try:
        send("initialize",{"clientInfo":{"name":"usage_glass","version":"0.1.0"}})
        send("initialized",notification=True)
        account=send("account/read",{"refreshToken":False}).get("account")
        if not account or account.get("type") not in ("chatgpt","chatgptAuthTokens"): raise RuntimeError("请先在终端使用 codex login 登录 ChatGPT 账户")
        if reset_credit is not None:
            if not idempotency_key: raise RuntimeError("A reset request requires an idempotency key")
            outcome = send("account/rateLimitResetCredit/consume", {"creditId": reset_credit, "idempotencyKey": idempotency_key}).get("outcome")
            if outcome not in ("reset", "alreadyRedeemed"):
                raise RuntimeError({"nothingToReset":"No eligible usage window to reset", "noCredit":"No reset credits available"}.get(outcome, "Reset was not completed"))
        result = normalize(account,send("account/rateLimits/read"))
        if "--profile" in sys.argv:
            result["profileEmail"] = account.get("email")
            try: result["activity"] = activity()
            except OSError: pass
        return result
    finally:
        selector.close()
        if proc.poll() is None: proc.terminate()
        try: proc.wait(timeout=3)
        except subprocess.TimeoutExpired: proc.kill(); proc.wait()
        diagnostics.close()

if __name__=="__main__":
    try:
        binary=sys.argv[1] if len(sys.argv)>1 and sys.argv[1] else shutil.which("codex")
        if not binary: raise RuntimeError("找不到 Codex CLI，请在设置中选择其可执行文件")
        reset_credit = None; request_key = None
        if "--consume-reset" in sys.argv:
            reset_credit = sys.argv[sys.argv.index("--consume-reset")+1]
            request_key = sys.argv[sys.argv.index("--idempotency-key")+1]
        print(json.dumps(fetch(binary, reset_credit, request_key),ensure_ascii=False))
    except Exception as e:
        print(str(e),file=sys.stderr); sys.exit(1)
