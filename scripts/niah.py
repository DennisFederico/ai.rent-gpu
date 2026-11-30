#!/usr/bin/env python3
"""Multi-needle "needle in a haystack" test against llama-swap (OpenAI-compatible API).

Haystack: one long book (no repetition). N needles ("The access code for the <name> vault is <6 digits>.") are
inserted at evenly spread depths. The document comes first and the question last, so every question about the
same document reuses the cached prompt: one long prefill per document, then each question costs only seconds.
Thinking is off and decoding is greedy (temperature 0): this measures retrieval only.

usage: niah.py --book pg2600.txt --model qwen38-q8-256k --tokens 200000 [--tokens 480000] --out results.jsonl
"""
import argparse
import json
import random
import re
import time
import urllib.request

BASE = "http://127.0.0.1:9090"
NAMES = ["Amber", "Basalt", "Cobalt", "Dune", "Ember", "Fjord", "Garnet", "Harbor",
         "Indigo", "Juniper", "Krypton", "Lantern"]


def post(path, body, timeout=3600):
    req = urllib.request.Request(BASE + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def n_tokens(model, text):
    return len(post(f"/upstream/{model}/tokenize", {"content": text})["tokens"])


def load_book(path):
    text = open(path, encoding="utf-8").read()
    start = text.find("*** START OF")
    end = text.find("*** END OF")
    text = text[text.find("\n", start) + 1:end] if start >= 0 and end > 0 else text
    return re.sub(r"\n{3,}", "\n\n", text.replace("\r", ""))


def needles(n, seed=7):
    rnd = random.Random(seed)
    return [(NAMES[i], f"{rnd.randrange(100000, 1000000)}") for i in range(n)]


def build_doc(book, n_chars, items):
    """Cut the book to n_chars and insert each needle at a paragraph break near its depth."""
    doc = book[:n_chars]
    depths = [(i + 0.5) / len(items) for i in range(len(items))]  # 6.25%, 18.75%, ... for 8 needles
    pieces, prev = [], 0
    for (name, code), d in zip(items, depths):
        pos = doc.find("\n\n", int(len(doc) * d))
        pos = len(doc) if pos < 0 else pos
        pieces += [doc[prev:pos], f"\n\nThe access code for the {name} vault is {code}.\n\n"]
        prev = pos
    pieces.append(doc[prev:])
    return "".join(pieces), depths


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--book", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--tokens", type=int, action="append", required=True, help="document size, repeatable")
    ap.add_argument("--needles", type=int, default=8)
    ap.add_argument("--out", required=True)
    ap.add_argument("--max-tokens", type=int, default=32, help="raise for Inkling 2: effort none still thinks a little")
    ap.add_argument("--effort", help="reasoning_effort for the chat template (Inkling 2), e.g. none")
    a = ap.parse_args()
    kwargs = {"enable_thinking": False}
    if a.effort:
        kwargs["reasoning_effort"] = a.effort

    book = load_book(a.book)
    items = needles(a.needles)
    # Tokens per char from a 200K-char sample (same tokenizer for every Qwen3.8 preset).
    ratio = n_tokens(a.model, book[:200000]) / 200000
    for target in a.tokens:
        n_chars = int(target / ratio)
        doc, depths = build_doc(book, n_chars, items)
        while n_tokens(a.model, doc) > target:  # trim until the document fits the target
            n_chars = int(n_chars * 0.99)
            doc, depths = build_doc(book, n_chars, items)
        doc_tokens = n_tokens(a.model, doc)
        print(f"== {a.model}: document {doc_tokens} tokens, {len(items)} needles", flush=True)
        for (name, code), d in zip(items, depths):
            q = (f"<document>\n{doc}\n</document>\n\nUsing only the document above: what is the access code for the "
                 f"{name} vault? Reply with the 6-digit code only.")
            t0 = time.time()
            try:
                r = post("/v1/chat/completions", {
                    "model": a.model, "messages": [{"role": "user", "content": q}],
                    "temperature": 0, "max_tokens": a.max_tokens,
                    "chat_template_kwargs": kwargs})
                answer = (r["choices"][0]["message"].get("content") or "").strip()
                tm = r.get("timings", {})
                err = None
            except Exception as e:  # keep going: an error is a result
                answer, tm, err = "", {}, str(e)
            rec = {"model": a.model, "doc_tokens": doc_tokens, "needle": name, "depth": round(d, 4),
                   "expected": code, "answer": answer, "ok": code in answer, "error": err,
                   "prompt_tokens": tm.get("prompt_n"), "prompt_s": round(tm.get("prompt_ms", 0) / 1000, 1),
                   "prompt_tps": round(tm.get("prompt_per_second", 0), 1), "wall_s": round(time.time() - t0, 1)}
            print(json.dumps(rec), flush=True)
            with open(a.out, "a") as f:
                f.write(json.dumps(rec) + "\n")


if __name__ == "__main__":
    main()
