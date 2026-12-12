import os, sys, subprocess, shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HUB = os.path.join(ROOT, "RobRush.lua")


def parse_ok(path):
    """luaparse via node - catches syntax errors before a user pastes it."""
    if not shutil.which("node"):
        print("node not found, skipping parse")
        return True
    js = (
        "const p=require(process.argv[2]+'/luaparse'),fs=require('fs');"
        "try{p.parse(fs.readFileSync(process.argv[1],'utf8'),{luaVersion:'5.3'});"
        "console.log('parse OK')}catch(e){console.log('parse FAIL '+e.message);process.exit(1)}"
    )
    moddir = os.environ.get("NODE_PATH", "")
    if moddir and os.path.isdir(os.path.join(moddir, "luaparse")):
        r = subprocess.run(["node", "-e", js, path, moddir], capture_output=True, text=True)
        print(r.stdout.strip() or r.stderr.strip())
        return r.returncode == 0
    print("luaparse not installed (npm i luaparse), skipping parse")
    return True


def run_mock():
    """Fengari = Lua 5.3, so the hub runs against test/mock.lua headless."""
    mock = os.path.join(ROOT, "test", "mock.lua")
    exe = shutil.which("fengari") or shutil.which("lua")
    if not exe:
        print("no lua interpreter (npm i fengari-node-cli), skipping runtime test")
        return True
    r = subprocess.run([exe, mock, HUB], capture_output=True, text=True, cwd=ROOT)
    out = (r.stdout + r.stderr).strip()
    print(out)
    checks = [
        "LOADED_OK",
        "loot fired prompt=true",
        "loot hold zeroed=true",
        "loot los off=true",
        "rewrite pos=true inst=true",
        "rewrite multi=true",
        "passthrough=true",
        "scanTarget=true name=Head",
        "render ok=true",
        "shootDirect fired=true",
        "shootDirect packet=true",
        "shootDirect no mouse=true",
        "color criminal=true",
        "color police=true",
        "color civilian=true",
        "alpha visible=true",
        "alpha hidden=true",
        "hidden keeps hue=true",
        "party empty no match=true",
        "party match=true",
        "party diff=true",
        "civ can kill civ=true",
        "cop blocked cop=true",
        "cop can kill crim=true",
        "cop check off=true",
        "party match=true",
        "party diff=true",
        "civ can kill civ=true",
        "cop blocked cop=true",
        "cop can kill crim=true",
        "cop check off=true",
        "hitbox grew=true",
        "hitbox no stack=true",
        "hitbox restored=true",
        "alert fired=true",
        "alert no spam=true",
        "alert rearmed=true",
        "accuracy applied=true",
        "nospread ease=true",
        "norecoil untouched=true",
        "norecoil zero=true",
        "accuracy restored=true",
        "reload applied=true",
        "fast reload=true",
        "fast reload rescale=true",
        "reload restored=true",
        "instant reload=true",
        "instant no div0=true",
        "instant restored=true",
        "rapid applied=true",
        "rapid cd=true",
        "rapid rpm=true",
        "rapid restored=true",
        "antiaim step=true",
        "antiaim keeps pos=true",
        "antiaim turns=true",
        "antiaim autorotate off=true",
        "antiaim spins=true",
        "antiaim restore=true",
        "antiaim static=true",
        "vehicle applied=true",
        "vehicle vtop=true",
        "vehicle a0=true",
        "vehicle passes through=true",
        "vehicle no compound=true",
        "vehicle rederive=true",
        "vehicle restored=true",
        "noclip stripped=true",
        "noclip released=true",
        "ground follow=true",
        "ground follow no fall=true",
        "ground follow no hit=true",
        "platform spawn=true",
        "platform follows=true",
        "platform level=true",
        "platform parks=true",
        "platform lands=true",
        "platform jump off=true",
        "platform despawn=true",
        "platform respawn=true",
        "autoreload idle=true",
        "autoreload fired=true",
        "autoreload packet=true",
        "autoreload cooldown=true",
        "installHook=false",
    ]
    missing = [c for c in checks if c not in out]
    if missing:
        print("FAILED checks:", ", ".join(missing))
        return False
    print("all checks passed")
    return True


if __name__ == "__main__":
    ok = parse_ok(HUB) and run_mock()
    sys.exit(0 if ok else 1)
