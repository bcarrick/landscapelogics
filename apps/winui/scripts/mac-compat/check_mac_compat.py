"""Reads Landscape Logics for Mac's Swift Codable model (LandscapeLogicsCore) and validates a project JSON against it,
the way Swift's synthesized JSONDecoder would: non-optional properties must be present (defaults don't
make a key optional), optionals may be missing or null, String-raw enums must match a case, Int must be
integral, Data is base64, [String: T] is an object, DesignObject switches on "type" (unknown -> raw JSON).

Usage: python3 check_mac_compat.py <LandscapeLogicsCore dir> <project.json> [...]"""
import base64, json, re, sys
from pathlib import Path

SKIP_STRUCTS = {"JSONValue"}


def parse(core: Path):
    structs, enums = {}, {}
    for f in core.rglob("*.swift"):
        src = f.read_text()
        src = re.sub(r"//[^\n]*", "", src)
        for m in re.finditer(r"\b(struct|enum)\s+(\w+)\s*:\s*([^{]*)\{", src):
            kind, name, conf = m.groups()
            if "Codable" not in conf:
                continue
            # body at nesting depth 1
            i, depth = m.end(), 1
            body = []
            line = ""
            while i < len(src) and depth:
                c = src[i]
                if c == "{":
                    if depth == 1:
                        line += "{"          # marks computed properties / methods on this line
                    depth += 1
                elif c == "}":
                    depth -= 1
                if depth == 1 and c not in "{}":
                    line += c
                if depth == 1 and c == "\n":
                    body.append(line); line = ""
                elif depth > 1 and c == "\n":
                    pass
                i += 1
            body.append(line)
            if kind == "enum":
                if "String" in conf:
                    cases = []
                    for ln in body:
                        ln = ln.strip()
                        if ln.startswith("case "):
                            for part in ln[5:].split(","):
                                part = part.strip()
                                if not part:
                                    continue
                                mm = re.match(r'(\w+)\s*=\s*"([^"]*)"', part)
                                cases.append(mm.group(2) if mm else part.split()[0])
                    enums[name] = cases
                continue
            if name in SKIP_STRUCTS:
                continue
            fields = {}
            for ln in body:
                ln = ln.strip()
                mm = re.match(r"(?:public\s+|private\(set\)\s+|public private\(set\)\s+)*var\s+(\w+)\s*(?::\s*([^=]+?))?\s*(?:=\s*(.+))?$", ln)
                if not mm or ln.startswith(("static", "public static")) or "{" in ln:
                    continue
                fname, ftype, default = mm.groups()
                if ftype is None:   # inferred from the default value
                    if default is None:
                        continue
                    d = default.strip()
                    if d in ("true", "false"):
                        ftype = "Bool"
                    elif re.fullmatch(r"-?\d+", d):
                        ftype = "Int"
                    elif re.fullmatch(r"-?[\d.]+", d):
                        ftype = "Double"
                    elif d.startswith('"'):
                        ftype = "String"
                    elif "." in d and d.split(".")[0] and d.split(".")[0][0].isupper():
                        ftype = d.split(".")[0]
                    else:
                        ftype = "Any"
                if "{" in (ftype or "") or ftype.strip().endswith("{"):   # computed property
                    continue
                fields[fname] = ftype.strip()
            structs[name] = fields
    return structs, enums


class Checker:
    def __init__(self, structs, enums):
        self.s, self.e = structs, enums
        self.errors = []

    def err(self, path, msg):
        self.errors.append(f"{path}: {msg}")

    def check(self, v, t, path):
        t = t.strip()
        if t.endswith("?"):
            if v is None:
                return
            return self.check(v, t[:-1], path)
        if v is None:
            return self.err(path, f"null for non-optional {t}")
        if t.startswith("[") and t.endswith("]"):
            inner = t[1:-1].strip()
            depth = 0
            for k, c in enumerate(inner):          # dictionary?
                if c in "[<":
                    depth += 1
                elif c in "]>":
                    depth -= 1
                elif c == ":" and depth == 0:
                    if not isinstance(v, dict):
                        return self.err(path, f"expected object for {t}, got {type(v).__name__}")
                    for kk, vv in v.items():
                        self.check(vv, inner[k + 1:], f"{path}.{kk}")
                    return
            if not isinstance(v, list):
                return self.err(path, f"expected array for {t}, got {type(v).__name__}")
            for k, vv in enumerate(v):
                self.check(vv, inner, f"{path}[{k}]")
            return
        if t in ("Double", "Float", "CGFloat"):
            if isinstance(v, bool) or not isinstance(v, (int, float)):
                self.err(path, f"expected number, got {json.dumps(v)[:40]}")
            return
        if t == "Int":
            if isinstance(v, bool) or not isinstance(v, (int, float)) or (isinstance(v, float) and not v.is_integer()):
                self.err(path, f"expected integer, got {json.dumps(v)[:40]}")
            return
        if t == "String":
            if not isinstance(v, str):
                self.err(path, f"expected string, got {json.dumps(v)[:40]}")
            return
        if t == "Bool":
            if not isinstance(v, bool):
                self.err(path, f"expected true/false, got {json.dumps(v)[:40]}")
            return
        if t == "Data":
            if not isinstance(v, str):
                return self.err(path, "expected base64 string")
            try:
                base64.b64decode(v, validate=True)
            except Exception:
                self.err(path, "not valid base64 (a data: URL prefix is not allowed)")
            return
        if t in ("JSONValue", "Any"):
            return
        if t == "DesignObject":
            if not isinstance(v, dict) or "type" not in v:
                return self.err(path, "object without type")
            name = {"house": "HouseObj", "wall": "WallObj", "hardscape": "HardscapeObj", "deck": "DeckObj",
                    "planter": "PlanterObj", "custom": "CustomObj", "pergola": "PergolaObj", "stairs": "StairsObj",
                    "kitchen": "KitchenObj", "plant": "PlantObj", "item": "ItemObj", "terrainLine": "TerrainLineObj",
                    "terrainPoint": "TerrainPointObj", "propertyLine": "PropertyLineObj", "label": "LabelObj"}.get(v["type"])
            if name:
                self.check(v, name, f"{path}<{v['type']}>")
            return
        if t in self.e:
            if v not in self.e[t]:
                self.err(path, f"{json.dumps(v)} is not one of {t} {self.e[t]}")
            return
        if t in self.s:
            if not isinstance(v, dict):
                return self.err(path, f"expected object for {t}")
            for fname, ftype in self.s[t].items():
                if fname not in v:
                    if not ftype.endswith("?"):
                        self.err(f"{path}.{fname}", f"missing (required {ftype})")
                    continue
                self.check(v[fname], ftype, f"{path}.{fname}")
            return
        self.err(path, f"unknown Swift type {t}")


def main():
    core = Path(sys.argv[1])
    structs, enums = parse(core)
    bad = 0
    for f in sys.argv[2:]:
        p = json.load(open(f))
        c = Checker(structs, enums)
        c.check(p, "Project", "project")
        print(f"== {f}: {'OK - decodes as a Landscape Logics for Mac Project' if not c.errors else str(len(c.errors)) + ' problem(s)'}")
        for e in c.errors[:60]:
            print("   ", e)
        bad += bool(c.errors)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()


def mac_resave(value, t, structs, enums):
    """What Landscape Logics for Mac writes back after opening a file: decode + encode drops every key its
    Swift model doesn't have (raw JSONValue parts and unknown object types are kept as they are)."""
    t = t.strip()
    if t.endswith("?"):
        return None if value is None else mac_resave(value, t[:-1], structs, enums)
    if t.startswith("[") and t.endswith("]"):
        inner = t[1:-1].strip()
        depth = 0
        for k, c in enumerate(inner):
            if c in "[<":
                depth += 1
            elif c in "]>":
                depth -= 1
            elif c == ":" and depth == 0:
                return {kk: mac_resave(vv, inner[k + 1:], structs, enums) for kk, vv in value.items()}
        return [mac_resave(v, inner, structs, enums) for v in value]
    if t == "DesignObject":
        name = {"house": "HouseObj", "wall": "WallObj", "hardscape": "HardscapeObj", "deck": "DeckObj",
                "planter": "PlanterObj", "custom": "CustomObj", "pergola": "PergolaObj", "stairs": "StairsObj",
                "kitchen": "KitchenObj", "plant": "PlantObj", "item": "ItemObj", "terrainLine": "TerrainLineObj",
                "terrainPoint": "TerrainPointObj", "propertyLine": "PropertyLineObj", "label": "LabelObj"}.get(value.get("type"))
        if not name:
            return value
        out = mac_resave(value, name, structs, enums)
        out["type"] = value["type"]
        return out
    if t in structs:
        out = {}
        for f, ft in structs[t].items():
            if f in value and value[f] is not None:
                out[f] = mac_resave(value[f], ft, structs, enums)
        return out
    return value
