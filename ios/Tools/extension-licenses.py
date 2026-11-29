#!/usr/bin/env python3
"""Collects the licence and notice files of what the extension runtime's host jar contains (docs/extensions-and-sync,
E-1) into ios/Licenses/ExtensionRuntime, which the app bundles with the runtime (ExtensionRuntime/licenses) and shows
in More > Open source licenses. The runtime's package (.github/workflows/ios-jvm.yml) brings the licence files of
the VM it links in (OpenJ9, OMR, the OpenJDK class library, libffi, zlib) and the runtime image's notices (jre/legal).

  extension-licenses.py RUNTIME DEPENDENCIES OUT
    RUNTIME:      the runtime's checkout with its submodules (ios/Vendor/oneechan-runtime).
    DEPENDENCIES: `./gradlew :host-embedded:dependencies --configuration runtimeClasspath` of the runtime's
                  extension-host (Gradle's cache then holds the jars and POMs).
    OUT:          the folder to write (replaced): ios/Licenses/ExtensionRuntime.

OUT/<component>/: the host's own code and what it is built from (COMPONENTS below), each with a component.toml in the
format of the runtime's package (name, version, license, declared, url, linking) and its licence files.
OUT/host/: the libraries. For each: its declared licences (its POM, or its parents'), the licence it is used under
(ELECTED below for those offering a choice), and its licence, notice and copyright files, taken from its jar, else
from its sources jar, else from the project's own repository (SOURCES below). index.tsv lists them; the files go in
host/<group>/<name>/. Artifacts that hold no classes (Kotlin Multiplatform roots, BOMs) are left out: nothing of theirs
is in the jar. The tool fails when a library offers a choice of licences that ELECTED does not make.
"""
import glob
import io
import json
import os
import re
import shutil
import subprocess
import sys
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
    "org.ow2.asm": "https://gitlab.ow2.org/asm/asm/-/raw/ASM_{vu}/LICENSE.txt",
    "org.antlr:antlr4-runtime": "https://raw.githubusercontent.com/antlr/antlr4/{v}/LICENSE.txt",
    # The project's licence (its Java runtime's sources carry the same BSD text, with the years 2005-2009).
    "org.antlr:antlr-runtime": "https://raw.githubusercontent.com/antlr/antlr3/master/tool/LICENSE.txt",
    "net.dongliu:apk-parser": "https://raw.githubusercontent.com/hsiafan/apk-parser/master/LICENSE",
    "org.brotli:dec": "https://raw.githubusercontent.com/google/brotli/v1.0.9/LICENSE",
    "org.slf4j:slf4j-api": "https://raw.githubusercontent.com/qos-ch/slf4j/v_{v}/LICENSE.txt",
    "com.ibm.icu:icu4j": "https://raw.githubusercontent.com/unicode-org/icu/release-{v}/LICENSE",
    "org.mozilla:rhino": ["https://raw.githubusercontent.com/mozilla/rhino/Rhino{vu}_Release/LICENSE.txt",
                          # The BSD (V8) and MIT notices of code Rhino includes.
                          "https://raw.githubusercontent.com/mozilla/rhino/Rhino{vu}_Release/NOTICE.txt"],
    "ch.qos.logback": "https://raw.githubusercontent.com/qos-ch/logback/v_{v}/LICENSE.txt",
    "com.github.Aliucord:axml": "https://raw.githubusercontent.com/Aliucord/axml/{v}/LICENSE.txt",
    "com.github.null2264:injekt-koin": "https://raw.githubusercontent.com/null2264/injekt-koin/{v}/LICENSE",
}

# NOTICE files (Apache License 2.0, section 4 d) that projects keep in their repository but not in their jars: added to
# the files of their libraries, at the version used.
NOTICES = {
    "org.jetbrains.kotlin": ["https://raw.githubusercontent.com/JetBrains/kotlin/v{v}/license/NOTICE.txt"],
    "org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm":
        ["https://raw.githubusercontent.com/Kotlin/kotlinx.coroutines/{v}/license/NOTICE.txt"],
    "org.jetbrains.kotlinx:kotlinx-coroutines-jdk8":
        ["https://raw.githubusercontent.com/Kotlin/kotlinx.coroutines/{v}/license/NOTICE.txt"],
    "org.jetbrains.kotlinx:atomicfu-jvm": ["https://raw.githubusercontent.com/Kotlin/kotlinx.atomicfu/{v}/license/NOTICE.txt"],
    "de.femtopedia.dex2jar": ["https://raw.githubusercontent.com/ThexXTURBOXx/dex2jar/{v}/NOTICE.txt"],
}
NOTICES.update({
    f"org.jetbrains.kotlinx:kotlinx-serialization-{name}-jvm":
        ["https://raw.githubusercontent.com/Kotlin/kotlinx.serialization/v{v}/license/NOTICE.txt"]
    for name in ("core", "json", "json-okio", "protobuf")
})

# Libraries whose POM declares no licence: what their repository's licence file says.
DECLARED = {
    "com.github.Aliucord:axml": "Apache-2.0 (LICENSE.txt of github.com/Aliucord/axml)",
}

# Licence texts that libraries are used under and do not all carry, written to host/.
TEXTS = {
    "Apache-2.0.txt": "https://www.apache.org/licenses/LICENSE-2.0.txt",
    "EPL-2.0.txt": "https://www.eclipse.org/org/documents/epl-2.0/EPL-2.0.txt",
}

# Licences under which the source code of what is distributed must be made available (MPL-2.0 section 3.2, EPL-2.0
# section 3.1): the libraries used under them get the URL of their sources jar in index.tsv.
SOURCE_LICENCES = r"Mozilla Public|MPL|Eclipse Public|EPL"

# Libraries that offer a choice of licences, and the one Bookmania uses them under (by group or group:name).
ELECTED = {
    # "dual-licensed under either the terms of the Eclipse Public License v2.0 ... or (per the licensee's choosing)
    # under the terms of the GNU Lesser General Public License version 2.1" (logback's LICENSE.txt).
    "ch.qos.logback": "EPL-2.0",
    # "JNA is dual-licensed under 2 alternative Open Source/Free licenses: LGPL 2.1 or later and Apache License 2.0
    # ... You can freely decide which license you want to apply to the project" (JNA's LICENSE).
    "net.java.dev.jna": "Apache-2.0",
}

# The host's own code and what it is built from, besides the libraries: (folder, name, licence, declared, url, linking,
# licence files in RUNTIME as (path, name to give it)). Each folder also gets the full text of the licences in TEXTS
# that its files are partly under (the last field).
COMPONENTS = [
    ("oneechan-runtime", "Oneechan runtime", "MPL-2.0",
     "MPL-2.0 for Oneechan's own code; files derived from other projects keep their licences and say so in their "
     "headers, among them Apache-2.0 files of the Android Open Source Project, Tachiyomi and dex2jar (see NOTICE)",
     "https://github.com/leros1337/oneechan-runtime",
     "The extension host (host/oneechan-host.jar), run by the embedded Java VM; the scripts that build the VM and the "
     "patches they apply to OpenJ9, OMR and the OpenJDK class library",
     [("LICENSE", "LICENSE"), ("NOTICE", "NOTICE")], ["Apache-2.0.txt"]),
    ("suwayomi-server", "Suwayomi-Server", "MPL-2.0 and Apache-2.0",
     "MPL-2.0 (LICENSE); its Android compatibility layer (AndroidCompat, from TachiWeb-Server) has Apache-2.0 files "
     "of the Android Open Source Project, Andy Bao, Square and others, and its Tachiyomi code (eu.kanade.tachiyomi) is "
     "Apache-2.0, Copyright 2015 Javier Tomás (LICENSE-eu.kanade.tachiyomi), as their headers say",
     "https://github.com/Suwayomi/Suwayomi-Server",
     "Its AndroidCompat layer and the Tachiyomi source API and extension loading code of its server, compiled into the "
     "extension host jar together with the runtime's modified copies (overlays)",
     [("extension-host/vendor/suwayomi/LICENSE", "LICENSE"),
      ("extension-host/vendor/suwayomi/server/src/main/kotlin/eu/kanade/tachiyomi/LICENSE",
       "LICENSE-eu.kanade.tachiyomi")], ["Apache-2.0.txt"]),
    ("android-api", "Android API (Android Open Source Project)", "Apache-2.0", "Apache-2.0",
     "https://android.googlesource.com/platform/frameworks/base",
     "Stub classes of the Android 11 API generated from frameworks/base api/current.txt, and Android classes copied "
     "into AndroidCompat and the runtime's android-compat (for example android.graphics.ColorMatrix), in the extension "
     "host jar",
     [("extension-host/android-stubs/api/LICENSE", "LICENSE"), ("extension-host/android-stubs/api/NOTICE", "NOTICE")],
     []),
]


def lookup(table, g, a):
    """The entry of g:a in table, or of its group or a parent group (com.twelvemonkeys for com.twelvemonkeys.common),
    as a list."""
    keys = [f"{g}:{a}"] + [".".join(g.split(".")[:n]) for n in range(len(g.split(".")), 1, -1)]
    for key in keys:
        if key in table:
            entry = table[key]
            return entry if isinstance(entry, list) else [entry]
    return []


def curl(*args):
    """curl's output, or None when the request fails (after retries) or the server answers with an error. Downloads go
    through curl rather than urllib: some servers (gitlab.ow2.org) answer urllib with a bot check page instead of the
    file."""
    result = subprocess.run(["curl", "-sfL", "--retry", "3", "--max-time", "120", *args], capture_output=True)
    return result.stdout if result.returncode == 0 else None


def get(url):
    data = curl(url)
    # A page in place of a file (a login or bot check): not a licence.
    if data is not None and re.match(rb"\s*<(!doctype html|html)", data[:200], re.IGNORECASE):
        sys.exit(f"{url} answered with an HTML page, not the file")
    return data


def exists(url):
    return curl("-I", "-o", "/dev/null", url) is not None


def local(g, a, v, ext):
    hits = glob.glob(f"{CACHE}/{g}/{a}/{v}/*/{a}-{v}{ext}")
    if not hits and ext in (".jar", "-sources.jar"):
        # Some artifacts name their jar otherwise (ca.gosyer:kotlin-multiplatform-appdirs-jvm:2.0.0 has
        # Kotlin-Multiplatform-AppDirs-jvm-1.1.0.jar): their Gradle module file names it.
        names = {n for m in glob.glob(f"{CACHE}/{g}/{a}/{v}/*/{a}-{v}.module") for n in module_files(m, ext)}
        hits = [h for h in glob.glob(f"{CACHE}/{g}/{a}/{v}/*/*") if os.path.basename(h) in names]
    return open(hits[0], "rb").read() if hits else None


def module_files(path, ext):
    """The jars that a Gradle module file lists for its library variants (ext .jar) or its sources (-sources.jar)."""
    with open(path) as f:
        module = json.load(f)
    names = set()
    for variant in module.get("variants", []):
        attributes = variant.get("attributes", {})
        if ext == ".jar":
            wanted = attributes.get("org.gradle.category") == "library"
        else:
            wanted = attributes.get("org.gradle.docstype") == "sources"
        if wanted:
            names |= {x["name"] for x in variant.get("files", []) if x["name"].endswith(".jar")}
    return names


def remote(g, a, v, ext):
    base = f"{GOOGLE if g.startswith('com.android') else CENTRAL}/{g.replace('.', '/')}/{a}/{v}"
    data = get(f"{base}/{a}-{v}{ext}")
    if data is None and ext == "-sources.jar":
        for m in glob.glob(f"{CACHE}/{g}/{a}/{v}/*/{a}-{v}.module"):
            for name in module_files(m, ext):
                data = data or get(f"{base}/{name}")
    return data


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


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()


def toml(fields):
    quote = lambda x: '"' + x.replace("\\", "\\\\").replace('"', '\\"') + '"'
    return "".join(f"{k} = {quote(v)}\n" for k, v in fields)


def components(runtime, out, texts):
    """The COMPONENTS, with their versions from the runtime's checkout."""
    commit = git("-C", runtime, "rev-parse", "HEAD")
    suwayomi = git("-C", runtime, "ls-tree", "HEAD", "extension-host/vendor/suwayomi").split()[2]
    metadata = open(os.path.join(runtime, "extension-host/android-stubs/api/METADATA")).read()
    tag = re.search(r'version: "([^"]+)"', metadata).group(1)
    aosp = re.search(r'commit: "([0-9a-f]+)"', metadata).group(1)
    versions = {
        "oneechan-runtime": f"commit {commit[:12]} (Bookmania's submodule ios/Vendor/oneechan-runtime)",
        "suwayomi-server": f"commit {suwayomi[:12]} (the runtime's submodule extension-host/vendor/suwayomi)",
        "android-api": f"{tag} (commit {aosp[:12]})",
    }
    for folder, name, licence, declared_as, url, linking, files, full in COMPONENTS:
        target = os.path.join(out, folder)
        os.makedirs(target)
        for path, as_name in files:
            shutil.copyfile(os.path.join(runtime, path), os.path.join(target, as_name))
        for text in full:
            with open(os.path.join(target, text), "wb") as f:
                f.write(texts[text])
        with open(os.path.join(target, "component.toml"), "w") as f:
            f.write(toml([("name", name), ("version", versions[folder]), ("license", licence),
                          ("declared", declared_as), ("url", url), ("linking", linking)]))


def elected(g, a):
    return ELECTED.get(f"{g}:{a}") or ELECTED.get(g)


def main():
    runtime, deps_file, out = sys.argv[1], sys.argv[2], sys.argv[3]
    text = open(deps_file).read()
    deps = sorted(set(m.group(1) + ":" + (m.group(3) or m.group(2))
                      for m in re.finditer(r"([\w.-]+:[\w.-]+):([\w.+-]+)(?: -> ([\w.+-]+))?", text)))
    texts = {name: get(url) for name, url in TEXTS.items()}
    failed = [name for name, data in texts.items() if not data]
    if failed:
        sys.exit(f"could not download {', '.join(failed)}")
    if os.path.exists(out):
        shutil.rmtree(out)
    os.makedirs(out)
    components(runtime, out, texts)
    host = os.path.join(out, "host")
    os.makedirs(host)
    rows, unchosen = [], []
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
            urls = [u.format(v=v, vu=v.replace(".", "_")) for u in lookup(SOURCES, g, a)]
            files = {os.path.basename(u): data for u in urls if (data := get(u)) is not None}
            origin = " ".join(urls) if files else ""
        for url in (u.format(v=v) for u in lookup(NOTICES, g, a)):
            data = get(url)
            if data is None:
                sys.exit(f"{g}:{a}:{v}: cannot download {url}")
            files[os.path.basename(url)] = data
            origin = f"{origin} + {url}" if origin else url
        folder = os.path.join(host, g, a)
        for name, data in files.items():
            target = os.path.join(folder, name.replace("/", "_"))
            os.makedirs(folder, exist_ok=True)
            with open(target, "wb") as f:
                f.write(data)
        licences = declared(g, a, v) or [DECLARED.get(f"{g}:{a}", "-")]
        used = elected(g, a) or (licences[0] if len(licences) == 1 else "")
        if not used:
            unchosen.append(f"{g}:{a}:{v} ({' | '.join(licences)})")
        source = "-"
        if used and re.search(SOURCE_LICENCES, used):
            base = f"{GOOGLE if g.startswith('com.android') else CENTRAL}/{g.replace('.', '/')}/{a}/{v}"
            source = f"{base}/{a}-{v}-sources.jar"
            if not exists(source):
                sys.exit(f"{g}:{a}:{v} is used under {used}, but has no sources jar at {source}")
        rows.append((g, a, v, " | ".join(licences), used or "-", source, origin or "-",
                     " ".join(sorted(n.replace("/", "_") for n in files)) or "-"))
    for name, data in texts.items():
        with open(os.path.join(host, name), "wb") as f:
            f.write(data)
    with open(os.path.join(host, "index.tsv"), "w") as f:
        f.write("group\tname\tversion\tdeclared licence\tused under\tsource code\tfiles from\tfiles\n")
        for row in rows:
            f.write("\t".join(row) + "\n")
    missing = [r for r in rows if r[7] == "-"]
    print(f"{len(rows)} libraries, {len(rows) - len(missing)} with licence files, {len(missing)} without:")
    for r in missing:
        print(f"  {r[0]}:{r[1]}:{r[2]}  {r[3]}")
    copyleft = [r for r in rows if re.search(r"GPL|General Public", r[4])]  # none: the tool shows any
    for r in copyleft:
        print(f"  used under a GPL-family licence: {r[0]}:{r[1]}:{r[2]}  {r[4]}")
    for r in rows:
        if r[5] != "-":
            print(f"  source code of {r[0]}:{r[1]}:{r[2]} ({r[4]}): {r[5]}")
    if unchosen:
        for u in unchosen:
            print(f"  no licence chosen (add it to ELECTED): {u}")
        sys.exit(1)


if __name__ == "__main__":
    main()
