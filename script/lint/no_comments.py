import ast
import io
import os
import re
import subprocess
import sys
import tokenize

HASH_EXTS = {".sh", ".bash", ".bats", ".yaml", ".yml", ".toml", ".repos", ".msg", ".cfg", ".ini", ".conf"}
HASH_NAMES = {"Dockerfile", "justfile", "CMakeLists.txt", ".gitignore", ".dockerignore", ".gitattributes", "Makefile"}
XML_EXTS = {".xml", ".launch", ".urdf", ".xacro", ".sdf"}
SKIP_NAMES = {"Cargo.lock"}
EXCLUDED_DIRS = (".base/", "test/fixtures/param_lint/")
TEMPLATE_MARKER = re.compile(r"#\s*managed by template")
TEMPLATE_BEGIN = re.compile(r"\s*#\s*managed by template\b.*\bbegin\b")
TEMPLATE_END = re.compile(r"\s*#\s*managed by template\b.*\bend\b")
YAML_LIKE = {".yaml", ".yml", ".toml", ".repos"}

ALLOWED_HASH = [
    re.compile(r"#\s*syntax="),
    re.compile(r"#\s*escape="),
    re.compile(r"#\s*check="),
    re.compile(r"#\s*shellcheck\s+(disable|enable|source|source-path|shell|external-sources)=\S"),
    re.compile(r"#\s*hadolint\s+(global\s+)?(ignore|shell)=\S"),
    re.compile(r"#\s*yamllint\s+(disable|enable|disable-line|disable-file)(\s|$)"),
    re.compile(r"#\s*SPDX-License-Identifier:"),
    re.compile(r"#\s*SPDX-FileCopyrightText:"),
]
ALLOWED_SLASH = [
    re.compile(r"//\s*SPDX-License-Identifier:"),
    re.compile(r"//\s*SPDX-FileCopyrightText:"),
]


def kind_of(path, text):
    name = os.path.basename(path)
    ext = os.path.splitext(name)[1]
    if name in SKIP_NAMES:
        return None
    if ext == ".rs":
        return "rust"
    if ext == ".py":
        return "python"
    if ext in XML_EXTS:
        return "xml"
    if ext in YAML_LIKE:
        return "yaml"
    if ext in HASH_EXTS or name in HASH_NAMES:
        return "shell"
    if name.startswith("Dockerfile") or name.startswith("justfile."):
        return "shell"
    if text.startswith("#!"):
        return "python" if "python" in text.split("\n", 1)[0] else "shell"
    return None


def allowed_hash(rest, lineno, at_line_start):
    if lineno == 1 and at_line_start and rest.startswith("#!"):
        return True
    if at_line_start and TEMPLATE_MARKER.match(rest):
        return True
    for pattern in ALLOWED_HASH:
        if pattern.match(rest):
            return " #" not in rest[1:]
    return False


def template_managed_lines(lines):
    managed = set()
    begin = None
    for lineno, line in enumerate(lines, 1):
        if begin is None and TEMPLATE_BEGIN.match(line):
            begin = lineno
        elif begin is not None and TEMPLATE_END.match(line):
            managed.update(range(begin + 1, lineno))
            begin = None
    return managed


def scan_hash(text, yaml_like):
    hits = []
    quote = None
    heredocs = []
    heredoc_strip = []
    lines = text.split("\n")
    managed = template_managed_lines(lines)
    for lineno, line in enumerate(lines, 1):
        if lineno in managed:
            quote = None
            continue
        if heredocs:
            probe = line.lstrip("\t") if heredoc_strip[0] else line
            if probe == heredocs[0]:
                heredocs.pop(0)
                heredoc_strip.pop(0)
            continue
        if yaml_like:
            quote = None
        i = 0
        n = len(line)
        while i < n:
            c = line[i]
            if quote == "'":
                if c == "'":
                    if yaml_like and i + 1 < n and line[i + 1] == "'":
                        i += 2
                        continue
                    quote = None
                i += 1
                continue
            if quote == '"':
                if c == "\\":
                    i += 2
                    continue
                if c == '"':
                    quote = None
                i += 1
                continue
            if c == "\\":
                i += 2
                continue
            if c in "'\"":
                prev = line[i - 1] if i > 0 else " "
                if yaml_like and (prev.isalnum() or prev == "_"):
                    i += 1
                    continue
                quote = c
                i += 1
                continue
            if c == "<" and line.startswith("<<", i) and not line.startswith("<<<", i):
                m = re.match(r"<<(-?)\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2", line[i:])
                if m:
                    heredocs.append(m.group(3))
                    heredoc_strip.append(m.group(1) == "-")
                    i += m.end()
                    continue
            if c == "#":
                prev = line[i - 1] if i > 0 else " "
                if i == 0 or prev.isspace() or (not yaml_like and prev in ";&|()"):
                    at_start = line[:i].strip() == ""
                    if not allowed_hash(line[i:], lineno, at_start):
                        hits.append(lineno)
                    break
            i += 1
    return hits


def scan_python(text):
    hits = []
    try:
        tokens = list(tokenize.generate_tokens(io.StringIO(text).readline))
    except (tokenize.TokenError, SyntaxError):
        return scan_hash(text, False)
    for tok in tokens:
        if tok.type == tokenize.COMMENT:
            lineno, col = tok.start
            at_start = tok.line[:col].strip() == ""
            if not allowed_hash(tok.string, lineno, at_start):
                hits.append(lineno)
    return hits


def scan_docstrings(text):
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return []
    hits = []
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        if not node.body:
            continue
        first = node.body[0]
        if isinstance(first, ast.Expr) and isinstance(first.value, ast.Constant) and isinstance(first.value.value, str):
            hits.append(first.lineno)
    return hits


def scan_rust(text):
    hits = []
    i = 0
    n = len(text)
    line = 1

    def advance(j):
        nonlocal line
        line += text.count("\n", i, j)
        return j

    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
            continue
        if text.startswith("//", i):
            end = text.find("\n", i)
            end = n if end == -1 else end
            body = text[i:end]
            if not any(p.match(body) for p in ALLOWED_SLASH):
                hits.append(line)
            i = end
            continue
        if text.startswith("/*", i):
            hits.append(line)
            depth = 1
            j = i + 2
            while j < n and depth:
                if text.startswith("/*", j):
                    depth += 1
                    j += 2
                elif text.startswith("*/", j):
                    depth -= 1
                    j += 2
                else:
                    j += 1
            i = advance(j)
            continue
        m = re.match(r"b?r(#*)\"", text[i:i + 300])
        if m and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_")):
            close = '"' + m.group(1)
            j = text.find(close, i + m.end())
            j = n if j == -1 else j + len(close)
            i = advance(j)
            continue
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            i = advance(min(j + 1, n))
            continue
        if c == "'":
            if text.startswith("\\", i + 1):
                j = text.find("'", i + 3)
                i = advance(n if j == -1 else j + 1)
                continue
            if i + 2 < n and text[i + 2] == "'":
                i = advance(i + 3)
                continue
        i += 1
    return hits


def scan_xml(text):
    hits = []
    for m in re.finditer(r"<!--", text):
        hits.append(text.count("\n", 0, m.start()) + 1)
    return hits


def tracked_files(root):
    out = subprocess.run(
        ["git", "-c", "safe.directory=*", "-C", root, "ls-files", "-s", "-z"],
        check=True, capture_output=True,
    ).stdout.decode()
    for entry in out.split("\0"):
        if not entry:
            continue
        meta, path = entry.split("\t", 1)
        if meta.split()[0] == "120000":
            continue
        if path.startswith(EXCLUDED_DIRS):
            continue
        yield path


def scan(root):
    findings = []
    for path in tracked_files(root):
        full = os.path.join(root, path)
        if not os.path.isfile(full) or os.path.islink(full):
            continue
        try:
            with open(full, encoding="utf-8") as f:
                text = f.read()
        except (UnicodeDecodeError, OSError):
            continue
        kind = kind_of(path, text)
        if kind == "rust":
            hits = scan_rust(text)
        elif kind == "python":
            hits = scan_python(text) + scan_docstrings(text)
        elif kind == "xml":
            hits = scan_xml(text)
        elif kind == "yaml":
            hits = scan_hash(text, True)
        elif kind == "shell":
            hits = scan_hash(text, False)
        else:
            continue
        lines = text.split("\n")
        for lineno in sorted(set(hits)):
            findings.append(f"{path}:{lineno}: {lines[lineno - 1].strip()}")
    return findings


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "."
    findings = scan(root)
    for f in findings:
        print(f)
    if findings:
        print(f"no_comments: {len(findings)} comment line(s) outside .base/", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
