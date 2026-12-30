import json
import pathlib
import sys
import urllib.request

NAMES = {"anthropic": "anthropic", "openai": "openai", "google": "gemini", "openrouter": "openrouter",
         "groq": "groq", "deepseek": "deepseek", "xai": "xai", "mistral": "mistral"}
OUT = pathlib.Path(__file__).parent.parent / "src" / "prices.json"


def rate(cost):
    read = cost.get("cache_read", cost["input"])
    return [cost["input"], cost["output"], read, cost.get("cache_write", cost["input"])]


def load():
    if len(sys.argv) > 1:
        return json.loads(pathlib.Path(sys.argv[1]).read_text())
    ask = urllib.request.Request("https://models.dev/api.json", headers={"User-Agent": "price-list"})
    return json.load(urllib.request.urlopen(ask, timeout=60))


found = load()
table = {}
for source, name in NAMES.items():
    models = {}
    for model, about in sorted(found[source]["models"].items()):
        cost = about.get("cost")
        if not cost or "input" not in cost or "output" not in cost:
            continue
        steps = [[0] + rate(cost)]
        for tier in cost.get("tiers", []):
            if tier.get("tier", {}).get("type") == "context":
                steps.append([tier["tier"]["size"]] + rate(tier))
        models[model] = steps
    table[name] = models
lines = [f'  {json.dumps(name)}: {{\n' + ",\n".join(f"    {json.dumps(m)}: {json.dumps(s)}" for m, s in models.items()) + "\n  }"
         for name, models in table.items()]
OUT.write_text("{\n" + ",\n".join(lines) + "\n}\n")
print({name: len(models) for name, models in table.items()})
