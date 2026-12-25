"""Collects what the website shares with the app: Eilik's drawing code, the app itself as a demo, and the pictures.
Run after changing the app: python3 website/build.py"""
import os, shutil, subprocess
here = os.path.dirname(os.path.abspath(__file__)); root = os.path.dirname(here)
app = open(root + "/web/index.html").read()
def cut(a, b):
    i = app.index(a); return app[i:app.index(b, i)]
parts = ["'use strict';\n// Made by build.py from the app's own code. Change web/index.html, not this file.\n",
         "const $=id=>document.getElementById(id), W=128, H=64, TAU=Math.PI*2;\nconst clamp=(v,a,b)=>Math.min(b,Math.max(a,v));\n",
         cut("const screenCanvas=", "\n") + "\n", cut("/* ---------- Face parts.", "/* ---------- State"), cut("const base=()=>", "\n") + "\n",
         cut("const pack=c=>", "const rotate="), cut("function paintBits", "function drawFace"),
         "const unb64=()=>new Uint8Array(1024);\n", cut("function drawFace", "/* ---------- Sound"),
         "// the game, without its sounds and scores\nconst best={climb:1e9},note1=()=>{},scream=()=>{},store=()=>{},SFX={};\n",
         cut("const put=(c,s", "function noise"), cut("const GAMES={", "const armsUp=")]
open(here + "/eilik.js", "w").write("".join(parts))
shutil.copy(root + "/web/index.html", here + "/demo.html")
shutil.copy(root + "/docs/eilik-player.png", here + "/img/minecraft.png")
blocks = root + "/minecraft-player/src/main/resources/assets/eilikplayer/textures/block/"
for f in sorted(os.listdir(blocks)):
    if "_on" not in f: shutil.copy(blocks + f, here + "/img/block-" + f)
print("website ready")
