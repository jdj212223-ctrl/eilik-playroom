"""Draws the block pictures and writes the block files. Run: python3 tools/assets.py"""
import json, os, struct, zlib
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../src/main/resources/")
B = {"walk": ("Walk", "9bb4c8", ["................", ".....##..##.....", ".....##..##.....", ".....##..##.....", "................", "......####......"], "minecraft:leather_boots"),
     "happy": ("Happy", "ffca4d", ["................", "....##....##....", "...#..#..#..#...", "................", ".....######.....", "......####......"], "minecraft:sunflower"),
     "angry": ("Angry", "e2553d", ["...##......##...", ".....##..##.....", "....###..###....", "....##....##....", "................", "......####......"], "minecraft:iron_sword"),
     "sad": ("Sad", "5b8fd6", ["......#..#......", "....##....##....", "....##....##....", "....##....##....", "......####......", ".....#....#....."], "minecraft:water_bucket"),
     "dance": ("Dance", "c667d8", ["......#######...", "......#.....#...", "......#.....#...", "......#.....#...", "....###...###...", "....###...###..."], "minecraft:note_block"),
     "sleep": ("Sleep", "4b4f8f", ["...#####........", "......#.........", ".....#....####..", "...#####....#...", "...........#....", "..........####.."], "minecraft:white_wool"),
     "love": ("Love", "f27ba5", ["....##....##....", "...####..####...", "...##########...", "....########....", "......####......", ".......##......."], "minecraft:poppy"),
     "laugh": ("Laugh", "ff9d3c", ["....#......#....", ".....#....#.....", "....#......#....", "...##########...", "....########....", "......####......"], "minecraft:cookie"),
     "shoot": ("Shoot", "8a949e", ["......####......", ".....#....#.....", "....#..##..#....", "....#..##..#....", ".....#....#.....", "......####......"], "minecraft:bow"),
     "fish": ("Fish", "37a7a4", ["................", "....#####...#...", "...#.#####.##...", "...##########...", "....#####..##...", "............#..."], "minecraft:cod"),
     "gift": ("Gift", "57b35a", ["....##....##....", "......#..#......", "...##########...", "...###.##.###...", "...###.##.###...", "...###.##.###..."], "minecraft:paper"),
     "magic": ("Magic", "7a4fd1", [".......##.......", "......####......", "...##########...", ".....######.....", ".....##..##.....", "....#......#...."], "minecraft:amethyst_shard"),
     "friend": ("Friend", "3fa9e0", ["...##......##...", "...##......##...", "..####....####..", "..#############.", "..####....####..", "...##......##..."], "minecraft:blue_dye")}
def png(path, px):
    c = lambda t, b: struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + c(b"IHDR", struct.pack(">IIBBBBB", 16, 16, 8, 2, 0, 0, 0)) + c(b"IDAT", zlib.compress(b"".join(b"\0" + b"".join(bytes(p) for p in r) for r in px))) + c(b"IEND", b""))
def put(path, data):
    path = R + path; os.makedirs(os.path.dirname(path), exist_ok=True); json.dump(data, open(path, "w"), indent=1)
rgb = lambda h: tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)); mix = lambda a, b, k: tuple(round(x + (y - x) * k) for x, y in zip(a, b))
lang = {"itemGroup.eilikplayer": "Eilik", "block.eilikplayer.only_eilik": "Only Eilik can use this block"}
for n, (name, color, art, extra) in B.items():
    base, dark = rgb(color), (15, 23, 38)
    for on in (False, True):
        glow = (255, 255, 255) if on else (115, 230, 255); px = [[mix(base, (0, 0, 0), .22) if x in (0, 15) or y in (0, 15) else base for x in range(16)] for y in range(16)]
        for y in range(4, 12):
            for x in range(1, 15): px[y][x] = dark
        for y, row in enumerate(art):
            for x, ch in enumerate(row):
                if ch == "#" and 0 < x < 15: px[5 + y][x] = glow
        if on:
            for x in range(16): px[0][x] = px[15][x] = mix(base, (255, 255, 255), .6)
        s = "_on" if on else ""
        png(R + f"assets/eilikplayer/textures/block/{n}{s}.png", px); put(f"assets/eilikplayer/models/block/{n}_block{s}.json", {"parent": "minecraft:block/cube_all", "textures": {"all": f"eilikplayer:block/{n}{s}"}})
    put(f"assets/eilikplayer/blockstates/{n}_block.json", {"variants": {"powered=false": {"model": f"eilikplayer:block/{n}_block"}, "powered=true": {"model": f"eilikplayer:block/{n}_block_on"}}})
    put(f"assets/eilikplayer/models/item/{n}_block.json", {"parent": f"eilikplayer:block/{n}_block"})
    put(f"data/eilikplayer/loot_tables/blocks/{n}_block.json", {"type": "minecraft:block", "pools": [{"rolls": 1, "entries": [{"type": "minecraft:item", "name": f"eilikplayer:{n}_block"}], "conditions": [{"condition": "minecraft:survives_explosion"}]}]})
    put(f"data/eilikplayer/recipes/{n}_block.json", {"type": "minecraft:crafting_shapeless", "ingredients": [{"item": "minecraft:iron_ingot"}, {"item": "minecraft:redstone"}, {"item": "minecraft:glass"}, {"item": extra}], "result": {"item": f"eilikplayer:{n}_block"}})
    lang[f"block.eilikplayer.{n}_block"] = f"Eilik {name} Block"
put("assets/eilikplayer/lang/en_us.json", lang)
