import concurrent.futures
import json
import pathlib
import re
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

U, G, L, B = "unsloth", "ggml-org", "lmstudio-community", "bartowski"

FAMILIES = [
    ("qwen4", "Qwen4", "Alibaba", "The newest Qwen. Uses only a part of itself at a time, so it is quick for its size", "tools vision thinking", [("35b", f"{U}/Qwen4-35B-A3B-GGUF")]),
    ("qwen3.8", "Qwen3.8", "Alibaba", "Strong at code and long tasks", "tools vision thinking code", [("27b", f"{U}/Qwen3.8-27B-GGUF"), ("flash-next", f"{U}/Qwen3.8-Flash-Next-GGUF")]),
    ("qwen3.6", "Qwen3.6", "Alibaba", "A solid all-rounder for bigger Macs", "tools vision thinking code", [("27b", f"{U}/Qwen3.6-27B-GGUF"), ("35b", f"{U}/Qwen3.6-35B-A3B-GGUF")]),
    ("qwen3.5", "Qwen3.5", "Alibaba", "One family from tiny to huge, good with tools", "tools vision thinking", [("0.8b", f"{U}/Qwen3.5-0.8B-GGUF"), ("2b", f"{U}/Qwen3.5-2B-GGUF"), ("4b", f"{U}/Qwen3.5-4B-GGUF"), ("9b", f"{U}/Qwen3.5-9B-GGUF"), ("27b", f"{U}/Qwen3.5-27B-GGUF"), ("35b", f"{U}/Qwen3.5-35B-A3B-GGUF"), ("122b", f"{U}/Qwen3.5-122B-A10B-GGUF"), ("397b", f"{U}/Qwen3.5-397B-A17B-GGUF")]),
    ("gemma4", "Gemma 4", "Google", "Writes well in many languages and sees pictures", "tools vision thinking", [("e2b", f"{U}/gemma-4-E2B-it-GGUF"), ("e4b", f"{U}/gemma-4-E4B-it-GGUF"), ("12b", f"{U}/gemma-4-12b-it-GGUF"), ("26b", f"{U}/gemma-4-26B-A4B-it-GGUF"), ("31b", f"{U}/gemma-4-31B-it-GGUF")]),
    ("gpt-oss", "gpt-oss", "OpenAI", "The open models from OpenAI, made for reasoning and tools", "tools thinking", [("20b", f"{G}/gpt-oss-20b-GGUF"), ("120b", f"{G}/gpt-oss-120b-GGUF")]),
    ("deepseek-v4.1", "DeepSeek V4.1 Flash", "DeepSeek", "Close to paid models, for the largest Macs", "tools thinking code", [("flash", f"{U}/DeepSeek-V4.1-Flash-1214-GGUF")]),
    ("deepseek-r1", "DeepSeek R1", "DeepSeek", "Thinks step by step before it answers", "thinking", [("1.5b", f"{U}/DeepSeek-R1-Distill-Qwen-1.5B-GGUF"), ("7b", f"{U}/DeepSeek-R1-Distill-Qwen-7B-GGUF"), ("8b", f"{U}/DeepSeek-R1-0528-Qwen3-8B-GGUF"), ("14b", f"{U}/DeepSeek-R1-Distill-Qwen-14B-GGUF"), ("32b", f"{U}/DeepSeek-R1-Distill-Qwen-32B-GGUF"), ("70b", f"{U}/DeepSeek-R1-Distill-Llama-70B-GGUF"), ("671b", f"{U}/DeepSeek-R1-GGUF")]),
    ("glm-5.3", "GLM-5.3", "Z.ai", "Built for long coding work", "tools thinking code", [("flash", f"{U}/GLM-5.3-Flash-GGUF"), ("full", f"{U}/GLM-5.3-GGUF")]),
    ("glm-4.7-flash", "GLM-4.7 Flash", "Z.ai", "A quick coding helper", "tools thinking code", [("30b", f"{U}/GLM-4.7-Flash-GGUF")]),
    ("muse-glimmer", "Muse Glimmer 1.5", "Meta", "The newest open model from Meta", "tools vision thinking", [("30b", f"{U}/Muse-Glimmer-1.5-30B-GGUF")]),
    ("llama4", "Llama 4", "Meta", "Reads very long texts and sees pictures", "tools vision", [("scout", f"{U}/Llama-4-Scout-17B-16E-Instruct-GGUF"), ("maverick", f"{U}/Llama-4-Maverick-17B-128E-Instruct-GGUF")]),
    ("llama3.3", "Llama 3.3", "Meta", "A well-known large model for conversation", "tools", [("70b", f"{U}/Llama-3.3-70B-Instruct-GGUF")]),
    ("llama3.2", "Llama 3.2", "Meta", "Small and light, for short questions", "tools", [("1b", f"{U}/Llama-3.2-1B-Instruct-GGUF"), ("3b", f"{U}/Llama-3.2-3B-Instruct-GGUF")]),
    ("llama3.1", "Llama 3.1", "Meta", "A popular older model", "tools", [("8b", f"{U}/Llama-3.1-8B-Instruct-GGUF")]),
    ("ministral3", "Ministral 3", "Mistral AI", "Small models that see pictures and use tools", "tools vision", [("3b", f"{U}/Ministral-3-3B-Instruct-2512-GGUF"), ("8b", f"{U}/Ministral-3-8B-Instruct-2512-GGUF"), ("14b", f"{U}/Ministral-3-14B-Instruct-2512-GGUF")]),
    ("mistral-small4", "Mistral Small 4", "Mistral AI", "Small in name only, for Macs with a lot of memory", "tools vision thinking", [("119b", f"{U}/Mistral-Small-4-119B-2603-GGUF")]),
    ("mistral-small3.2", "Mistral Small 3.2", "Mistral AI", "Reliable with instructions and European languages", "tools vision", [("24b", f"{U}/Mistral-Small-3.2-24B-Instruct-2506-GGUF")]),
    ("mistral-nemo", "Mistral Nemo", "Mistral AI", "Good for stories and conversation", "tools", [("12b", f"{B}/Mistral-Nemo-Instruct-2407-GGUF")]),
    ("devstral2", "Devstral 2", "Mistral AI", "Made for coding agents", "tools vision code", [("24b", f"{U}/Devstral-Small-2-24B-Instruct-2512-GGUF"), ("123b", f"{U}/Devstral-2-123B-Instruct-2512-GGUF")]),
    ("magistral", "Magistral", "Mistral AI", "Mistral that thinks before it answers", "tools vision thinking", [("24b", f"{U}/Magistral-Small-2509-GGUF")]),
    ("qwen3-coder", "Qwen3 Coder", "Alibaba", "Made for code and agents", "tools code", [("30b", f"{U}/Qwen3-Coder-30B-A3B-Instruct-GGUF"), ("next", f"{U}/Qwen3-Coder-Next-GGUF"), ("480b", f"{U}/Qwen3-Coder-480B-A35B-Instruct-GGUF")]),
    ("qwen3", "Qwen3", "Alibaba", "The older generation, still widely used", "tools thinking", [("0.6b", f"{U}/Qwen3-0.6B-GGUF"), ("1.7b", f"{U}/Qwen3-1.7B-GGUF"), ("4b", f"{U}/Qwen3-4B-GGUF"), ("8b", f"{U}/Qwen3-8B-GGUF"), ("14b", f"{U}/Qwen3-14B-GGUF"), ("30b", f"{U}/Qwen3-30B-A3B-GGUF"), ("32b", f"{U}/Qwen3-32B-GGUF"), ("235b", f"{U}/Qwen3-235B-A22B-GGUF")]),
    ("qwen3-vl", "Qwen3 VL", "Alibaba", "Reads pictures, screenshots and documents", "tools vision", [("2b", f"{U}/Qwen3-VL-2B-Instruct-GGUF"), ("4b", f"{U}/Qwen3-VL-4B-Instruct-GGUF"), ("8b", f"{U}/Qwen3-VL-8B-Instruct-GGUF"), ("30b", f"{U}/Qwen3-VL-30B-A3B-Instruct-GGUF"), ("32b", f"{U}/Qwen3-VL-32B-Instruct-GGUF")]),
    ("qwen3-next", "Qwen3 Next", "Alibaba", "Large but quick, needs a lot of memory", "tools", [("80b", f"{U}/Qwen3-Next-80B-A3B-Instruct-GGUF")]),
    ("qwen2.5-coder", "Qwen2.5 Coder", "Alibaba", "Older code models in small sizes", "tools code", [("1.5b", "Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF"), ("3b", "Qwen/Qwen2.5-Coder-3B-Instruct-GGUF"), ("7b", "Qwen/Qwen2.5-Coder-7B-Instruct-GGUF"), ("14b", "Qwen/Qwen2.5-Coder-14B-Instruct-GGUF"), ("32b", "Qwen/Qwen2.5-Coder-32B-Instruct-GGUF")]),
    ("gemma3", "Gemma 3", "Google", "The older Gemma, from very small up", "vision", [("270m", f"{U}/gemma-3-270m-it-GGUF"), ("1b", f"{U}/gemma-3-1b-it-GGUF"), ("4b", f"{U}/gemma-3-4b-it-GGUF"), ("12b", f"{U}/gemma-3-12b-it-GGUF"), ("27b", f"{U}/gemma-3-27b-it-GGUF")]),
    ("medgemma2", "MedGemma 2", "Google", "Trained on medical text and pictures. Not a doctor", "vision thinking", [("e4b", f"{U}/medgemma-2-E4B-it-GGUF"), ("26b", f"{U}/medgemma-2-26B-A4B-it-GGUF")]),
    ("nemotron3.5", "Nemotron 3.5", "NVIDIA", "Quick models with long memory", "tools thinking", [("bolt-e4b", f"{U}/NVIDIA-Nemotron-3.5-Bolt-E4B-GGUF"), ("lightning-30b", f"{U}/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-GGUF"), ("bolt-74b", f"{U}/NVIDIA-Nemotron-3.5-Bolt-74B-A9B-GGUF"), ("super-120b", f"{U}/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-GGUF")]),
    ("nemotron3", "Nemotron 3", "NVIDIA", "The earlier Nemotron, from small to giant", "tools thinking", [("4b", f"{U}/NVIDIA-Nemotron-3-Nano-4B-GGUF"), ("30b", f"{U}/Nemotron-3-Nano-30B-A3B-GGUF"), ("550b", f"{U}/NVIDIA-Nemotron-3-Ultra-550B-A55B-GGUF")]),
    ("phi4", "Phi-4", "Microsoft", "Good at maths and logic for its size", "", [("mini", f"{U}/Phi-4-mini-instruct-GGUF"), ("14b", f"{U}/phi-4-GGUF")]),
    ("granite4.2", "Granite 4.2", "IBM", "Tidy models for work and tools", "tools", [("3b", "ibm-granite/granite-4.2-3b-GGUF"), ("8b", "ibm-granite/granite-4.2-8b-GGUF"), ("30b", "ibm-granite/granite-4.2-30b-GGUF")]),
    ("lfm3", "LFM3", "Liquid AI", "Tiny and very quick", "tools", [("1.7b", "LiquidAI/LFM3-1.7B-GGUF")]),
    ("lfm2.5", "LFM2.5", "Liquid AI", "Light models that start at once", "tools", [("350m", "LiquidAI/LFM2.5-350M-GGUF"), ("1.2b", "LiquidAI/LFM2.5-1.2B-Instruct-GGUF"), ("2.6b", "LiquidAI/LFM2.5-2.6B-GGUF"), ("8b", "LiquidAI/LFM2.5-8B-A1B-GGUF"), ("24b", "LiquidAI/LFM2.5-24B-A2B-GGUF")]),
    ("bielik", "Bielik", "SpeakLeash", "Polish models, trained on Polish texts", "", [("1.5b", "speakleash/Bielik-1.5B-v3.0-Instruct-GGUF"), ("4.5b", "speakleash/Bielik-4.5B-v3.0-Instruct-GGUF"), ("7b", "speakleash/Bielik-Minitron-7B-v3.0-Instruct-GGUF"), ("11b", "speakleash/Bielik-11B-v3.2-Instruct-GGUF")]),
    ("apertus", "Apertus", "Swiss AI", "Open data and training, over a thousand languages", "tools", [("8b", f"{U}/Apertus-8B-Instruct-2509-GGUF"), ("70b", f"{U}/Apertus-70B-Instruct-2509-GGUF")]),
    ("minimax-m3.1", "MiniMax M3.1 Flash", "MiniMax", "Agent work on the largest Macs", "tools thinking code", [("flash", f"{U}/MiniMax-M3.1-Flash-GGUF")]),
    ("kimi-k3", "Kimi K3", "Moonshot AI", "One of the largest open models", "tools vision thinking code", [("full", f"{U}/Kimi-K3-GGUF")]),
    ("inkling2", "Inkling 2", "Thinking Machines", "A newer family for conversation and tools", "tools thinking", [("mini", f"{U}/Inkling-2-Mini-GGUF"), ("small", f"{U}/Inkling-2-Small-GGUF")]),
    ("ornith", "Ornith", "Ornith", "Made for coding agents", "tools code", [("9b", f"{U}/Ornith-1.0-9B-GGUF"), ("35b", f"{U}/Ornith-1.0-35B-GGUF"), ("122b", f"{U}/Ornith-1.5-122B-GGUF")]),
    ("seed-oss", "Seed OSS", "ByteDance", "Lets you set how long it thinks", "tools thinking", [("36b", f"{L}/Seed-OSS-36B-Instruct-GGUF")]),
    ("ernie4.5", "ERNIE 4.5", "Baidu", "Quick for its size, best in English and Chinese", "", [("21b", f"{U}/ERNIE-4.5-21B-A3B-PT-GGUF")]),
    ("olmo3", "Olmo 3", "Ai2", "Fully open, from data to weights", "thinking", [("32b", f"{L}/Olmo-3-32B-Think-GGUF")]),
    ("falcon-h1", "Falcon H1", "TII", "Small models with long memory", "", [("0.5b", "tiiuae/Falcon-H1-0.5B-Instruct-GGUF"), ("1.5b", "tiiuae/Falcon-H1-1.5B-Instruct-GGUF"), ("3b", "tiiuae/Falcon-H1-3B-Instruct-GGUF"), ("7b", "tiiuae/Falcon-H1-7B-Instruct-GGUF"), ("34b", "tiiuae/Falcon-H1-34B-Instruct-GGUF")]),
    ("smollm", "SmolLM", "Hugging Face", "Tiny models for simple jobs", "", [("360m", "HuggingFaceTB/SmolLM2-360M-Instruct-GGUF"), ("1.7b", "HuggingFaceTB/SmolLM2-1.7B-Instruct-GGUF"), ("3b", f"{G}/SmolLM3-3B-GGUF")]),
]

QUANTS = ["UD-Q4_K_M", "Q4_K_M", "MXFP4_MOE", "MXFP4", "UD-Q4_K_XL", "Q4_K_S", "Q4_0", "Q8_0"]
SKIP = ("mmproj", "mtp", "dflash", "eagle", "draft", "imatrix")


def fetch(url, data=None):
    for wait in (2, 6, 15, 0):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "bax"})
            with urllib.request.urlopen(request, timeout=30) as reply:
                return json.load(reply)
        except (urllib.error.URLError, TimeoutError, ValueError) as error:
            if getattr(error, "code", 0) in (401, 403, 404) or not wait:
                raise
            time.sleep(wait)


def choose(tree):
    sets = {}
    for item in tree:
        path = item.get("path", "")
        name = path.rsplit("/", 1)[-1]
        if path.endswith(".gguf") and "lfs" in item and not any(s in name.lower() for s in SKIP):
            sets.setdefault(re.sub(r"-\d{5}-of-\d{5}", "", path), []).append(item)
    for quant in QUANTS:
        found = [k for k in sets if re.search(rf"[-._]{re.escape(quant)}\.gguf$", k, re.I)]
        if found:
            files = sets[min(found, key=len)]
            whole = [i for i in files if not re.search(r"-\d{5}-of-\d{5}", i["path"])]
            return quant, whole or sorted(files, key=lambda i: i["path"])
    return None, []


def eyes(tree):
    found = [i for i in tree if "mmproj" in i.get("path", "").lower() and i["path"].endswith(".gguf") and "lfs" in i]
    rank = lambda i: next((n for n, q in enumerate(("mmproj-f16", "f16", "bf16", "q8")) if q in i["path"].lower()), 9)
    return min(found, key=rank) if found else None


def header(url):
    request = urllib.request.Request(url, headers={"User-Agent": "bax", "Range": "bytes=0-262143"})
    with urllib.request.urlopen(request, timeout=30) as reply:
        data = reply.read(262144)
    plain = {0: "B", 1: "b", 2: "H", 3: "h", 4: "I", 5: "i", 6: "f", 7: "?", 10: "Q", 11: "q", 12: "d"}
    at, out = 24, {}

    def take(code):
        nonlocal at
        value = struct.unpack_from("<" + code, data, at)[0]
        at += struct.calcsize(code)
        return value

    def words():
        nonlocal at
        length = take("Q")
        at += length
        return data[at - length:at].decode("utf-8", "replace")

    def value(kind):
        if kind == 8:
            return words()
        if kind == 9:
            inner = take("I")
            return [value(inner) for _ in range(take("Q"))]
        return take(plain[kind])

    try:
        for _ in range(struct.unpack_from("<Q", data, 16)[0]):
            key = words()
            if key.startswith("tokenizer."):
                break
            out[key.split(".", 1)[-1]] = value(take("I"))
    except struct.error:
        pass
    return out


def size(job):
    label, repo = job
    info = fetch(f"https://huggingface.co/api/models/{repo}?expand[]=sha&expand[]=gguf&expand[]=tags&expand[]=gated")
    revision = info["sha"]
    tree = fetch(f"https://huggingface.co/api/models/{repo}/tree/{revision}?recursive=true&limit=1000")
    quant, files = choose(tree)
    if not files or info.get("gated"):
        raise ValueError("no usable file")
    pack = lambda i: {"path": i["path"], "bytes": i["size"], "sha256": i["lfs"]["oid"]}
    weights = sum(i["size"] for i in files)
    gguf = info.get("gguf") or {}
    moe = re.search(r"(\d+(?:\.\d+)?)B-A(\d+(?:\.\d+)?)B", repo)
    out = {"id": label, "repo": repo, "revision": revision, "quant": quant.replace("UD-", ""), "files": [pack(i) for i in files]}
    out["context"] = gguf.get("context_length") or 0
    out["license"] = next((t[8:] for t in info.get("tags", []) if t.startswith("license:")), "")
    if moe:
        out["active"] = round(float(moe[2]) / float(moe[1]), 4)
    else:
        about = header(f"https://huggingface.co/{repo}/resolve/{revision}/{urllib.parse.quote(files[0]['path'])}")
        experts, used = about.get("expert_count") or 0, about.get("expert_used_count") or 0
        if experts and used:
            out["active"] = round(min(1, used / experts + 0.055), 4)
    look = eyes(tree)
    if look:
        out["eyes"] = pack(look)
    return out, weights, gguf.get("architecture")


def main():
    jobs = [(f, s) for f in FAMILIES for s in f[5]]
    done = {}
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        runs = {pool.submit(size, s): (f[0], s) for f, s in jobs}
        for run in concurrent.futures.as_completed(runs):
            name, wanted = runs[run]
            try:
                done[(name, wanted[0])] = run.result()
            except Exception as error:
                print("missing", name, wanted, error, file=sys.stderr)
    library = []
    for name, title, maker, about, tags, sizes in FAMILIES:
        found = [done[(name, s[0])] for s in sizes if (name, s[0]) in done]
        if not found:
            continue
        found.sort(key=lambda f: f[1])
        tags = [t for t in tags.split() if t != "vision" or any("eyes" in f[0] for f in found)]
        library.append({"name": name, "title": title, "maker": maker, "about": about, "tags": tags, "sizes": [f[0] for f in found]})
        for out, weights, arch in found:
            print(f"{name:18}{out['id']:14}{weights / 1e9:7.1f} GB {out['quant']:10} {len(out['files'])} files ctx {out['context']:8} {arch} {out['license']} {'eyes' if 'eyes' in out else ''} {out.get('active', '')}")
    target = pathlib.Path(__file__).parent.parent / "src/local/library.json"
    target.parent.mkdir(exist_ok=True)
    rows = ",\n".join(json.dumps(f, ensure_ascii=False) for f in library)
    target.write_text(f"[\n{rows}\n]\n")
    print(len(library), "families", sum(len(f["sizes"]) for f in library), "sizes")


main()
