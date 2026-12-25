#!/usr/bin/env python3
"""Lets a model you downloaded with Ollama control Eilik. Everything stays on this computer.

1. Open Eilik Playroom and turn on "Let Minecraft and AI apps control Eilik" in the Agents tab.
2. Run:  python3 ollama_eilik.py <model>      (pick a model that supports tools)
"""
import json, os, sys, urllib.error, urllib.request

EILIK = os.environ.get("EILIK_URL", "http://127.0.0.1:47831")
OLLAMA = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
web = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def call(url, body=None, timeout=10):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data, {"Content-Type": "application/json"} if data else {})
    try:
        with web.open(req, timeout=timeout) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        text = e.read().decode(errors="replace")
        try: return json.loads(text)
        except ValueError: return {"error": text or str(e)}


def tool(status):
    pick = lambda k: {"type": "string", "enum": status[k]}
    return {"type": "function", "function": {"name": "eilik_act", "description": "Make the Eilik desk robot next to the user show a face or words, move, and make a sound.",
            "parameters": {"type": "object", "properties": {"eyes": pick("eyes"), "mouth": pick("mouth"), "extra": pick("extra"), "move": pick("move"), "sound": pick("sound"),
                           "words": {"type": "string", "description": "Short text to show instead of a face"}, "seconds": {"type": "number", "minimum": 1, "maximum": 60}}}}}


def turn(model, messages, tools):
    for _ in range(6):                        # a few robot actions per answer is plenty
        m = call(OLLAMA + "/api/chat", {"model": model, "messages": messages, "tools": tools, "stream": False}, 300)
        if "error" in m: raise SystemExit("Ollama says: " + str(m["error"]))
        m = m["message"]; messages.append(m)
        if not m.get("tool_calls"): return m.get("content", "")
        for c in m["tool_calls"]:
            args = c["function"].get("arguments") or {}
            if isinstance(args, str): args = json.loads(args)
            keep = {k: v for k, v in args.items() if v not in ("", None)}
            messages.append({"role": "tool", "tool_name": "eilik_act", "content": json.dumps(call(EILIK + "/v1/act", {**keep, "from": model}))})
    return ""


def main():
    if len(sys.argv) != 2: raise SystemExit(__doc__)
    try: status = call(EILIK + "/v1/status")
    except OSError: raise SystemExit('Open Eilik Playroom and turn on "Let Minecraft and AI apps control Eilik" in the Agents tab.')
    messages = [{"role": "system", "content": "You live in Eilik, a small desk robot. Show how you feel with eilik_act on every answer, and keep your answers short."}]
    print("Talking to Eilik. Press Control-C to stop." + ("" if status["connected"] else " Eilik isn't connected, so only the preview moves."))
    try:
        while True:
            text = input("You: ").strip()
            if text:
                messages.append({"role": "user", "content": text})
                print("Eilik:", turn(sys.argv[1], messages, [tool(status)]))
    except (KeyboardInterrupt, EOFError): print()
    except OSError as e: raise SystemExit(f"Can't reach Ollama or Eilik Playroom: {e}")


if __name__ == "__main__": main()
