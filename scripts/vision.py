#!/usr/bin/env python3
"""Image-input check against llama-swap (OpenAI-compatible API), for the "look at the Unity Game view" use case.

Draws a synthetic 1280x720 game-view screenshot with known layout: sky and ground, a red cube, a large blue sphere and
a green cylinder, a health bar (70 % full), a score label, a minimap, a PLAY button and a Settings button that is
clipped by the right screen edge. Each model gets the image as a base64 data URL (the same way Kilo sends a
screenshot) and must answer in JSON. Every answer is scored against the known layout:
  reads text, health %, 3x3 screen region of 7 items, left-to-right order, largest object, PLAY button centre
  (percent of width/height, +-7 points), and which UI element is clipped.
Reading "SCORE 4270" also proves the image reached the model: it cannot be guessed.

usage: vision.py [--base http://127.0.0.1:9090] [--model qwen4-q8-256k ...] [--save scene.png] [--out results.jsonl]
With no --model, every model llama-swap lists is tested (each load is a swap: ~20-60 s).
"""
import argparse
import base64
import io
import json
import re
import time
import urllib.request

from PIL import Image, ImageDraw, ImageFont

W, H = 1280, 720
TRUTH = {
    "score_text": "SCORE 4270",
    "play_button_text": "PLAY",
    "health_percent": 70,
    "regions": {
        "health_bar": "top-left", "score_label": "top-center", "minimap": "top-right",
        "cube": "middle-left", "sphere": "middle-center", "cylinder": "middle-right",
        "play_button": "bottom-center",
    },
    "left_to_right": ["cube", "sphere", "cylinder"],
    "largest_object": "sphere",
    "play_button_center_pct": [50, 88],
    "clipped_element": "settings",
}

PROMPT = """This is a screenshot of a Unity game's Game view. Inspect it and answer with JSON only, no prose:
{
  "score_text": "<the score label text exactly as shown>",
  "play_button_text": "<text on the large button at the bottom>",
  "health_percent": <how full the health bar is, 0-100>,
  "regions": {"health_bar": "<r>", "score_label": "<r>", "minimap": "<r>", "cube": "<r>", "sphere": "<r>",
              "cylinder": "<r>", "play_button": "<r>"},
  "left_to_right": ["<the three 3D objects (cube, sphere, cylinder) ordered from left to right>"],
  "largest_object": "<cube, sphere or cylinder: the one that covers the most screen area>",
  "play_button_center_pct": [<x of the PLAY button centre as % of image width>, <y as % of image height>],
  "clipped_element": "<the UI element that is cut off by a screen edge, or none>"
}
Each <r> is one of: top-left, top-center, top-right, middle-left, middle-center, middle-right, bottom-left,
bottom-center, bottom-right (the image split into a 3x3 grid)."""


def font(size):
    for name in ("arialbd.ttf", "DejaVuSans-Bold.ttf", "Arial Bold.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default(size)


def scene():
    im = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(im)
    horizon = 330
    for y in range(horizon):                                   # sky gradient
        t = y / horizon
        d.line([(0, y), (W, y)], fill=(int(90 + 80 * t), int(150 + 60 * t), int(230 + 20 * t)))
    for y in range(horizon, H):                                # ground
        t = (y - horizon) / (H - horizon)
        d.line([(0, y), (W, y)], fill=(int(70 + 40 * t), int(110 + 40 * t), int(60 + 20 * t)))
    for i in range(-12, 13):                                   # perspective grid
        d.line([(W / 2 + i * 25, horizon), (W / 2 + i * 160, H)], fill=(60, 95, 55), width=1)
    # red cube, centre (250, 400)
    d.polygon([(195, 345), (305, 345), (305, 455), (195, 455)], fill=(200, 40, 40))
    d.polygon([(195, 345), (230, 315), (340, 315), (305, 345)], fill=(235, 90, 90))
    d.polygon([(305, 345), (340, 315), (340, 425), (305, 455)], fill=(140, 25, 25))
    # blue sphere, centre (640, 380), radius 120
    for r in range(120, 0, -2):
        k = 1 - r / 120
        d.ellipse([640 - r - 30 * k, 380 - r - 30 * k, 640 + r - 30 * k, 380 + r - 30 * k],
                  fill=(int(30 + 150 * k), int(70 + 150 * k), int(200 + 55 * k)))
    # green cylinder, centre (1030, 400)
    d.rectangle([985, 340, 1075, 460], fill=(40, 160, 70))
    d.ellipse([985, 445, 1075, 475], fill=(40, 160, 70))
    d.ellipse([985, 325, 1075, 355], fill=(90, 210, 110))
    # UI: health bar (top-left), 70 % full
    d.rounded_rectangle([30, 30, 330, 62], 6, fill=(30, 30, 30), outline=(240, 240, 240), width=2)
    d.rounded_rectangle([34, 34, 34 + int(292 * 0.70), 58], 4, fill=(220, 40, 40))
    d.text((40, 70), "HP", font=font(22), fill=(255, 255, 255))
    # score label (top-centre)
    f = font(34)
    tw = d.textlength(TRUTH["score_text"], font=f)
    d.text(((W - tw) / 2, 28), TRUTH["score_text"], font=f, fill=(255, 230, 80), stroke_width=2, stroke_fill=(0, 0, 0))
    # minimap (top-right)
    d.rectangle([1080, 20, 1260, 200], fill=(25, 35, 30), outline=(230, 230, 230), width=3)
    for x, y, c in ((1120, 120, (200, 40, 40)), (1170, 110, (60, 120, 230)), (1220, 120, (40, 160, 70))):
        d.ellipse([x - 6, y - 6, x + 6, y + 6], fill=c)
    d.polygon([(1170, 170), (1162, 186), (1178, 186)], fill=(255, 255, 255))
    # PLAY button (bottom-centre), centre (640, 634) = (50 %, 88 %)
    d.rounded_rectangle([540, 604, 740, 664], 12, fill=(250, 170, 30), outline=(255, 255, 255), width=3)
    f = font(36)
    tw = d.textlength("PLAY", font=f)
    d.text((640 - tw / 2, 614), "PLAY", font=f, fill=(40, 25, 10))
    # Settings button, clipped by the right edge (bottom-right)
    d.rounded_rectangle([1180, 610, 1380, 664], 12, fill=(90, 90, 110), outline=(255, 255, 255), width=3)
    d.text((1200, 620), "Settings", font=font(30), fill=(255, 255, 255))
    return im


def post(base, path, body, timeout=1800):
    req = urllib.request.Request(base + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def parse(text):
    text = re.sub(r"<think>.*?</think>", "", text or "", flags=re.S)
    m = re.search(r"\{.*\}", text, re.S)
    return json.loads(m.group(0)) if m else None


def norm(s):
    return re.sub(r"[^a-z0-9 ]", "", str(s).lower().replace("_", " ").replace("centre", "center")).strip()


def score(a):
    checks = {}
    checks["score_text"] = norm(a.get("score_text")) == norm(TRUTH["score_text"])
    checks["play_text"] = norm(a.get("play_button_text")) == "play"
    try:
        checks["health_pct"] = abs(float(a.get("health_percent")) - TRUTH["health_percent"]) <= 12
    except (TypeError, ValueError):
        checks["health_pct"] = False
    reg = a.get("regions") or {}
    for k, v in TRUTH["regions"].items():
        checks["region:" + k] = re.sub(r"[\s_-]+", "-", str(reg.get(k, "")).lower().strip()).replace(
            "centre", "center") == v
    checks["order"] = [norm(x) for x in a.get("left_to_right") or []] == TRUTH["left_to_right"]
    checks["largest"] = norm(a.get("largest_object")) == "sphere"
    try:
        x, y = (float(v) for v in a.get("play_button_center_pct"))
        checks["play_pos"] = abs(x - 50) <= 7 and abs(y - 88) <= 7
    except (TypeError, ValueError):
        checks["play_pos"] = False
    checks["clipped"] = "setting" in norm(a.get("clipped_element"))
    return checks


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://127.0.0.1:9090")
    ap.add_argument("--model", action="append")
    ap.add_argument("--save")
    ap.add_argument("--out")
    ap.add_argument("--max-tokens", type=int, default=8192)
    args = ap.parse_args()

    im = scene()
    if args.save:
        im.save(args.save)
    buf = io.BytesIO()
    im.save(buf, "PNG")
    url = "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode()
    models = args.model or [m["id"] for m in
                            json.load(urllib.request.urlopen(args.base + "/v1/models", timeout=60))["data"]]

    for model in models:
        body = {"model": model, "max_tokens": args.max_tokens, "messages": [{"role": "user", "content": [
            {"type": "image_url", "image_url": {"url": url}}, {"type": "text", "text": PROMPT}]}]}
        t = time.time()
        rec = {"model": model}
        try:
            d = post(args.base, "/v1/chat/completions", body)
            msg = d["choices"][0]["message"]
            rec.update(seconds=round(time.time() - t), finish=d["choices"][0]["finish_reason"],
                       prompt_tokens=d.get("usage", {}).get("prompt_tokens"),
                       completion_tokens=d.get("usage", {}).get("completion_tokens"),
                       gen_tps=round(d.get("timings", {}).get("predicted_per_second", 0), 1),
                       answer=msg.get("content"))
            a = parse(msg.get("content"))
            checks = score(a) if a else {}
            rec.update(parsed=a is not None, passed=sum(checks.values()), total=len(score({})),
                       failed=[k for k, v in checks.items() if not v])
        except Exception as e:  # report and go on with the next model
            rec.update(seconds=round(time.time() - t), error=repr(e))
        line = (f"{model}: {rec.get('passed', 0)}/{rec.get('total', len(score({})))} "
                f"({rec.get('seconds')} s, prompt {rec.get('prompt_tokens')} tok, {rec.get('gen_tps')} t/s)")
        if rec.get("error"):
            line += " ERROR " + rec["error"]
        elif not rec.get("parsed"):
            line += " no JSON in answer"
        elif rec["failed"]:
            line += " failed: " + ", ".join(rec["failed"])
        print(line, flush=True)
        if args.out:
            with open(args.out, "a", encoding="utf-8") as f:
                f.write(json.dumps(rec) + "\n")


if __name__ == "__main__":
    main()
