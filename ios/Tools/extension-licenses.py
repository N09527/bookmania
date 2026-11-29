#!/usr/bin/env python3
"""Collects the licence and notice files of the libraries in the extension host's jar (docs/extensions-and-sync,
E-1) into ios/Licenses/ExtensionHost, which the app bundles with the extension runtime.

  extension-licenses.py DEPENDENCIES OUT
    DEPENDENCIES: `./gradlew :host-embedded:dependencies --configuration runtimeClasspath` of the runtime's
                  extension-host (Gradle's cache then holds the jars and POMs).
    OUT:          the folder to write (replaced).

For each library: its declared licences (its POM, or its parents'), and its licence, notice and copyright files,
taken from its jar, else from its sources jar on Maven Central, else from the project's own repository (SOURCES
below). index.tsv lists them; the files go in <group>/<name>/. Artifacts that hold no classes (Kotlin Multiplatform
roots, BOMs) are left out: nothing of theirs is in the jar.
"""
import glob
import io
import os
import re
import shutil
import subprocess
import sys
import urllib.request
import xml.etree.ElementTree as ET
import zipfile

CACHE = os.path.expanduser("~/.gradle/caches/modules-2/files-2.1")
CENTRAL = "https://repo1.maven.org/maven2"
GOOGLE = "https://dl.google.com/dl/android/maven2"
NAMES = ("license", "licence", "notice", "copyright", "copying")

# Licence files of projects whose jars and sources jars have none: the file in the project's repository at the
# version used.
SOURCES = {
    "com.twelvemonkeys": "https://raw.githubusercontent.com/haraldk/TwelveMonkeys/twelvemonkeys-{v}/LICENSE.txt",
    "org.ow2.asm": "https://gitlab.ow2.org/asm/asm/-/raw/master/LICENSE.txt",
    "org.antlr:antlr4-runtime": "https://raw.githubusercontent.com/antlr/antlr4/{v}/LICENSE.txt",
    "org.antlr:antlr-runtime": "https://raw.githubusercontent.com/antlr/antlr3/master/runtime/Java/src/main/resources/META-INF/LICENSE",
    "net.dongliu:apk-parser": "https://raw.githubusercontent.com/hsiafan/apk-parser/master/LICENSE",
    "org.brotli:dec": "https://raw.githubusercontent.com/google/brotli/v1.0.9/LICENSE",
    "org.slf4j:slf4j-api": "https://raw.githubusercontent.com/qos-ch/slf4j/v_{v}/LICENSE.txt",
    "com.ibm.icu:icu4j": "https://raw.githubusercontent.com/unicode-org/icu/release-{vu}/LICENSE",
    "org.mozilla:rhino": "https://raw.githubusercontent.com/mozilla/rhino/Rhino{vu}_Release/LICENSE.txt",
    "ch.qos.logback": "https://raw.githubusercontent.com/qos-ch/logback/v_{v}/LICENSE.txt",
}


def get(url):
    try:
        with urllib.request.urlopen(url, timeout=60) as r:
            return r.read()
    except Exception:
        return None


def local(g, a, v, ext):
    hits = glob.glob(f"{CACHE}/{g}/{a}/{v}/*/{a}-{v}{ext}")
    return open(hits[0], "rb").read() if hits else None


def remote(g, a, v, ext):
    base = GOOGLE if g.startswith("com.android") else CENTRAL
    return get(f"{base}/{g.replace('.', '/')}/{a}/{v}/{a}-{v}{ext}")


def strip(tag):
    return tag.split("}")[-1]


def declared(g, a, v, depth=0):
    pom = local(g, a, v, ".pom") or remote(g, a, v, ".pom")
    if not pom:
        return []
    root = ET.fromstring(re.sub(rb"<\?xml[^>]*\?>", b"", pom))
    found, parent = [], None
    for child in root:
        if strip(child.tag) == "licenses":
            for lic in child:
                fields = {strip(f.tag): (f.text or "").strip() for f in lic}
                found.append(fields.get("name") or fields.get("url", "?"))
        if strip(child.tag) == "parent":
            p = {strip(f.tag): (f.text or "").strip() for f in child}
            parent = (p.get("groupId"), p.get("artifactId"), p.get("version"))
    if not found and parent and depth < 5:
        return declared(*parent, depth + 1)
    return found


def licence_files(data):
    """Licence-like files in a jar: {name in jar: bytes}."""
    out = {}
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        for name in z.namelist():
            base = os.path.basename(name).lower()
            if name.endswith("/") or base.endswith((".class", ".java", ".kt")):
                continue
            if any(k in base for k in NAMES):
                out[name] = z.read(name)
    return out


def main():
    deps_file, out = sys.argv[1], sys.argv[2]
    text = open(deps_file).read()
    deps = sorted(set(m.group(1) + ":" + (m.group(3) or m.group(2))
                      for m in re.finditer(r"([\w.-]+:[\w.-]+):([\w.+-]+)(?: -> ([\w.+-]+))?", text)))
    if os.path.exists(out):
        shutil.rmtree(out)
    os.makedirs(out)
    rows = []
    for dep in deps:
        g, a, v = dep.split(":")
        jar = local(g, a, v, ".jar")
        if jar is None:
            continue  # no classes of its own (Kotlin Multiplatform root, BOM)
        files, origin = licence_files(jar), "jar"
        if not files:
            sources = local(g, a, v, "-sources.jar") or remote(g, a, v, "-sources.jar")
            files, origin = (licence_files(sources), "sources jar") if sources else ({}, "")
        if not files:
            url = SOURCES.get(f"{g}:{a}") or SOURCES.get(g)
            if url:
                url = url.format(v=v, vu=v.replace(".", "_"))
                data = get(url)
                if data:
                    files, origin = {os.path.basename(url): data}, url
        folder = os.path.join(out, g, a)
        for name, data in files.items():
            target = os.path.join(folder, name.replace("/", "_"))
            os.makedirs(folder, exist_ok=True)
            with open(target, "wb") as f:
                f.write(data)
        rows.append((g, a, v, " | ".join(declared(g, a, v)) or "-", origin or "-",
                     " ".join(sorted(n.replace("/", "_") for n in files)) or "-"))
    with open(os.path.join(out, "index.tsv"), "w") as f:
        f.write("group\tname\tversion\tdeclared licence\tfiles from\tfiles\n")
        for row in rows:
            f.write("\t".join(row) + "\n")
    missing = [r for r in rows if r[5] == "-"]
    print(f"{len(rows)} libraries, {len(rows) - len(missing)} with licence files, {len(missing)} without:")
    for r in missing:
        print(f"  {r[0]}:{r[1]}:{r[2]}  {r[3]}")


if __name__ == "__main__":
    main()
