#!/usr/bin/env bash
# Biblioteca compartilhada de validacao, backup e restauracao integral — R14.13

check_required_tools() {
  local req_cmd
  for req_cmd in tar python3 sha256sum stat find visudo getfacl setfacl flock; do
    if ! command -v "$req_cmd" >/dev/null 2>&1; then
      echo "[ERRO] Ferramenta obrigatoria ausente: ${req_cmd}" >&2
      return 1
    fi
  done
  return 0
}

validate_dir_chain_no_symlinks() {
  local label="$1"
  local target_path="$2"
  python3 - "$label" "$target_path" <<'PY'
import os, stat, sys
label, target = sys.argv[1:3]
if not target or not target.startswith("/"):
    raise SystemExit(f"Caminho absoluto obrigatorio para {label}: {target!r}")
norm = os.path.normpath(target)
cur = "/"
for part in [p for p in norm.split("/") if p]:
    cur = "/" + part if cur == "/" else cur + "/" + part
    try:
        st = os.lstat(cur)
    except OSError as exc:
        raise SystemExit(f"Caminho inacessivel na cadeia de {label} ({cur}): {exc}")
    if stat.S_ISLNK(st.st_mode):
        raise SystemExit(f"Symlink proibido na cadeia de {label}: {cur}")
    if not stat.S_ISDIR(st.st_mode):
        raise SystemExit(f"Esperado diretorio real em {label}: {cur}")
PY
}

validate_backup_integrity() {
  local bk_dir="$1"
  local expected_base_dir="$2"

  if [[ -z "$bk_dir" || ! -d "$bk_dir" || -L "$bk_dir" ]]; then
    echo "[ERRO CRÍTICO] Diretorio de backup invalido ou simbolico: '${bk_dir}'." >&2
    return 1
  fi
  validate_dir_chain_no_symlinks "BACKUP_DIR" "$bk_dir" || return 1

  if [[ ! -f "${bk_dir}/BACKUP_COMPLETE" || -L "${bk_dir}/BACKUP_COMPLETE" || \
        ! -f "${bk_dir}/MANIFEST.sha256" || -L "${bk_dir}/MANIFEST.sha256" || \
        ! -f "${bk_dir}/state.env" || -L "${bk_dir}/state.env" ]]; then
    echo "[ERRO CRÍTICO] Backup incompleto (BACKUP_COMPLETE, MANIFEST.sha256 ou state.env ausente/simbolico) em '${bk_dir}'." >&2
    return 1
  fi

  python3 - "$bk_dir" "$expected_base_dir" <<'PY'
import base64, hashlib, json, os, pathlib, stat, sys, tarfile

bk_dir, expected_base_dir = sys.argv[1:3]
canon_base = os.path.realpath(expected_base_dir)

def parse_kv(path):
    data = {}
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\r\n")
            if not line or "=" not in line:
                raise SystemExit(f"Linha invalida em {path}: {line!r}")
            k, v = line.split("=", 1)
            if k in data:
                raise SystemExit(f"Chave duplicada em {path}: {k!r}")
            data[k] = v
    return data

# F6: Vinculacao do backup (format_version, install_id, attempt_id, base_dir)
complete = parse_kv(os.path.join(bk_dir, "BACKUP_COMPLETE"))
if complete.get("format_version") != "r14.13":
    raise SystemExit(f"Versao de backup incompatível: {complete.get('format_version')!r}")
if not complete.get("install_id") or not complete.get("attempt_id"):
    raise SystemExit("BACKUP_COMPLETE sem install_id ou attempt_id.")
bk_base = complete.get("base_dir", "")
if bk_base != expected_base_dir or os.path.normpath(bk_base) != os.path.normpath(expected_base_dir):
    raise SystemExit(f"Backup vinculado a outro BASE_DIR: '{bk_base}' != '{expected_base_dir}'")

state = parse_kv(os.path.join(bk_dir, "state.env"))
for req_k in ("DEST_EXEC_EXISTED", "DEST_SUDOERS_EXISTED", "DEPLOY_HISTORY_EXISTED"):
    if state.get(req_k) not in ("0", "1"):
        raise SystemExit(f"state.env invalido para {req_k}: {state.get(req_k)!r}")

# F5: Conjunto esperado derivado de fonte confiavel/independente (state.env + contrato R14.13)
expected_files = {
    "app-tree.tar",
    "metadata.json",
    "base-dir.facl",
    "acls.facl",
    "state.env",
    "docker-compose.yml.bak",
    "env.bak",
}
if state["DEST_EXEC_EXISTED"] == "1":
    expected_files.add("remote-deploy.sh.bak")
if state["DEST_SUDOERS_EXISTED"] == "1":
    expected_files.add("territorios-deploy.sudoers.bak")

manifest_path = os.path.join(bk_dir, "MANIFEST.sha256")
seen_files = {}
with open(manifest_path, "r", encoding="utf-8") as mf:
    for raw_line in mf:
        line = raw_line.rstrip("\r\n")
        if not line:
            raise SystemExit("Linha vazia nao permitida em MANIFEST.sha256")
        if "  " not in line:
            raise SystemExit(f"Formato invalido em MANIFEST.sha256: {line!r}")
        digest, fname = line.split("  ", 1)
        if len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
            raise SystemExit(f"Hash SHA-256 invalido em MANIFEST.sha256: {digest!r}")
        if not fname or fname.startswith("/") or "/" in fname or "\\" in fname or fname in (".", ".."):
            raise SystemExit(f"Caminho inseguro em MANIFEST.sha256: {fname!r}")
        if fname in seen_files:
            raise SystemExit(f"Caminho duplicado em MANIFEST.sha256: {fname!r}")
        seen_files[fname] = digest

omitted = expected_files - set(seen_files.keys())
extra = set(seen_files.keys()) - expected_files
if omitted:
    raise SystemExit(f"Arquivos omitidos em MANIFEST.sha256: {sorted(omitted)}")
if extra:
    raise SystemExit(f"Arquivos extras nao autorizados em MANIFEST.sha256: {sorted(extra)}")

for fname, expected_digest in sorted(seen_files.items()):
    fpath = os.path.join(bk_dir, fname)
    try:
        st = os.lstat(fpath)
    except OSError as exc:
        raise SystemExit(f"Artefato do backup ausente '{fname}': {exc}")
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        raise SystemExit(f"Artefato do backup nao e arquivo regular: '{fname}'")
    h = hashlib.sha256()
    with open(fpath, "rb") as fh:
        while True:
            chunk = fh.read(65536)
            if not chunk:
                break
            h.update(chunk)
    actual_digest = h.hexdigest()
    if actual_digest != expected_digest:
        raise SystemExit(f"Hash divergente em '{fname}': {actual_digest} != {expected_digest}")

# Valida metadata.json e app-tree.tar + correspondencia mutua
meta = json.load(open(os.path.join(bk_dir, "metadata.json"), "r", encoding="utf-8"))
meta_entries = {}
for e in meta.get("entries", []):
    rel_b = base64.b64decode(e["relpath_b64"])
    rel_s = os.fsdecode(rel_b)
    if not rel_s or rel_s.startswith("/"):
        raise SystemExit(f"Caminho invalido em metadata.json: {rel_s!r}")
    parts = pathlib.PurePosixPath(rel_s).parts
    if any(p in ("", ".", "..") for p in parts):
        raise SystemExit(f"Traversal em metadata.json: {rel_s!r}")
    if e.get("type") not in ("f", "d", "l"):
        raise SystemExit(f"Tipo invalido em metadata.json para {rel_s!r}: {e.get('type')!r}")
    if rel_s in meta_entries:
        raise SystemExit(f"Caminho duplicado em metadata.json: {rel_s!r}")
    dest = os.path.normpath(os.path.join(canon_base, *parts))
    if dest != canon_base and not dest.startswith(canon_base + os.sep):
        raise SystemExit(f"Escape em metadata.json: {rel_s!r}")
    meta_entries[rel_s] = e

tar_entries = {}
tar_path = os.path.join(bk_dir, "app-tree.tar")
with tarfile.open(tar_path, "r") as tf:
    for m in tf:
        raw = m.name
        if not raw or raw.startswith("/") or os.path.isabs(raw):
            raise SystemExit(f"Caminho absoluto no backup TAR: {raw!r}")
        norm = raw[2:] if raw.startswith("./") else raw
        norm = norm.rstrip("/")
        if norm in ("", "."):
            continue
        parts = pathlib.PurePosixPath(norm).parts
        if any(p in ("", ".", "..") for p in parts):
            raise SystemExit(f"Traversal no backup TAR: {raw!r}")
        if m.islnk():
            raise SystemExit(f"Hardlink proibido no backup TAR: {raw!r}")
        if not (m.isreg() or m.isdir() or m.issym()):
            raise SystemExit(f"Tipo especial nao permitido no backup TAR: {raw!r}")
        if norm in tar_entries:
            raise SystemExit(f"Caminho duplicado no backup TAR: {norm!r}")
        dest = os.path.normpath(os.path.join(canon_base, *parts))
        if dest != canon_base and not dest.startswith(canon_base + os.sep):
            raise SystemExit(f"Escape no backup TAR: {raw!r}")
        if m.issym():
            link_target = m.linkname
            if not link_target:
                raise SystemExit(f"Symlink vazio no backup TAR: {raw!r}")
            if os.path.isabs(link_target):
                resolved_link = os.path.normpath(link_target)
            else:
                resolved_link = os.path.normpath(os.path.join(os.path.dirname(dest), link_target))
            if resolved_link != canon_base and not resolved_link.startswith(canon_base + os.sep):
                raise SystemExit(f"Symlink escapa da arvore autorizada no TAR: {raw!r} -> {link_target!r}")
        tar_entries[norm] = m

if set(tar_entries.keys()) != set(meta_entries.keys()):
    raise SystemExit(
        f"Divergencia entre app-tree.tar e metadata.json: "
        f"tar-meta={sorted(set(tar_entries)-set(meta_entries))} meta-tar={sorted(set(meta_entries)-set(tar_entries))}"
    )
PY
}

restore_from_backup() {
  local bk_dir="$1"
  local base_dir="$2"
  local dest_exec="$3"
  local dest_sudoers="$4"
  local skip_global_visudo="${5:-0}"
  local restore_errors=0
  local log_entries=""

  check_required_tools || return 1
  validate_dir_chain_no_symlinks "BASE_DIR" "$base_dir" || return 1

  if [[ -z "$bk_dir" || ! -d "$bk_dir" || -L "$bk_dir" ]]; then
    echo "[ERRO CRÍTICO] Diretorio de backup invalido: '${bk_dir}'." >&2
    return 1
  fi

  # Trava exclusiva para evitar restauracao concorrente
  exec 9>"${bk_dir}/.restore.lock" || {
    echo "[ERRO CRÍTICO] Nao foi possivel abrir lock de restauracao em '${bk_dir}'." >&2
    return 1
  }
  if ! flock -x 9; then
    echo "[ERRO CRÍTICO] Outra restauracao ja esta em andamento em '${bk_dir}'." >&2
    exec 9>&-
    return 1
  fi

  if ! validate_backup_integrity "$bk_dir" "$base_dir"; then
    flock -u 9 2>/dev/null || true
    exec 9>&-
    return 1
  fi

  # 1. Restaura arquivos administrativos substituidos
  if grep -qxF "DEST_SUDOERS_EXISTED=1" "${bk_dir}/state.env"; then
    local su_dir tmp_su
    su_dir="$(dirname -- "$dest_sudoers")"
    tmp_su="$(mktemp "${su_dir}/.restore-sudoers.XXXXXX")" || tmp_su=""
    if [[ -n "$tmp_su" ]] && install -o root -g root -m 0440 "${bk_dir}/territorios-deploy.sudoers.bak" "$tmp_su" && visudo -c -f "$tmp_su" >/dev/null 2>&1 && mv -fT -- "$tmp_su" "$dest_sudoers"; then
      chmod 0440 "$dest_sudoers" || restore_errors=1
      chown root:root "$dest_sudoers" || restore_errors=1
    else
      rm -f -- "$tmp_su" 2>/dev/null || true
      echo "[ERRO RESTAURACAO] Falha ao restaurar sudoers em '${dest_sudoers}'." >&2
      restore_errors=1
    fi
  else
    rm -f -- "$dest_sudoers" || restore_errors=1
  fi
  if (( skip_global_visudo != 1 )); then
    if ! visudo -c >/dev/null 2>&1; then
      echo "[ERRO RESTAURACAO] visudo -c falhou apos restaurar '${dest_sudoers}'." >&2
      restore_errors=1
    fi
  fi

  if grep -qxF "DEST_EXEC_EXISTED=1" "${bk_dir}/state.env"; then
    install -o root -g root -m 0755 "${bk_dir}/remote-deploy.sh.bak" "$dest_exec" || {
      echo "[ERRO RESTAURACAO] Falha ao restaurar executor '${dest_exec}'." >&2
      restore_errors=1
    }
  else
    rm -f -- "$dest_exec" || restore_errors=1
  fi

  # Remove .deploy-history se nao existia antes da instalacao
  if grep -qxF "DEPLOY_HISTORY_EXISTED=0" "${bk_dir}/state.env" && [[ -e "${base_dir}/.deploy-history" || -L "${base_dir}/.deploy-history" ]]; then
    if [[ -L "${base_dir}/.deploy-history" ]]; then
      rm -f -- "${base_dir}/.deploy-history" || restore_errors=1
    else
      rm -rf -- "${base_dir}/.deploy-history" || restore_errors=1
    fi
  fi

  # 2. Restaura conteudo integral a partir de app-tree.tar + metadados de metadata.json
  if ! python3 - "$bk_dir" "$base_dir" <<'PY'
import base64, hashlib, json, os, pathlib, shutil, stat, sys, tarfile, tempfile

bk_dir, base_dir = sys.argv[1:3]
canon_base = os.path.realpath(base_dir)
meta = json.load(open(os.path.join(bk_dir, "metadata.json"), "r", encoding="utf-8"))
tar_path = os.path.join(bk_dir, "app-tree.tar")
failures = []

def ensure_no_symlink_components(rel_parts):
    cur = canon_base
    for p in rel_parts:
        cur = os.path.join(cur, p)
        try:
            st = os.lstat(cur)
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(st.st_mode):
            raise RuntimeError(f"Symlink inesperado no caminho de destino: {cur}")
        if not stat.S_ISDIR(st.st_mode):
            raise RuntimeError(f"Componente nao e diretorio real: {cur}")

# Restaura diretorios primeiro (ordem crescente de profundidade), depois arquivos e symlinks
with tarfile.open(tar_path, "r") as tf:
    members = [m for m in tf if (m.name[2:] if m.name.startswith("./") else m.name).rstrip("/") not in ("", ".")]
    dir_members = [m for m in members if m.isdir()]
    other_members = [m for m in members if not m.isdir()]
    dir_members.sort(key=lambda m: len(pathlib.PurePosixPath((m.name[2:] if m.name.startswith("./") else m.name).rstrip("/")).parts))

    for m in dir_members:
        norm = (m.name[2:] if m.name.startswith("./") else m.name).rstrip("/")
        parts = pathlib.PurePosixPath(norm).parts
        dst = os.path.join(canon_base, *parts)
        try:
            ensure_no_symlink_components(parts[:-1])
            if os.path.islink(dst):
                os.unlink(dst)
            elif os.path.exists(dst) and not os.path.isdir(dst):
                os.unlink(dst)
            os.makedirs(dst, exist_ok=True)
        except Exception as exc:
            failures.append(f"dir {dst}: {exc}")

    for m in other_members:
        norm = (m.name[2:] if m.name.startswith("./") else m.name).rstrip("/")
        parts = pathlib.PurePosixPath(norm).parts
        dst = os.path.join(canon_base, *parts)
        parent = os.path.dirname(dst)
        try:
            ensure_no_symlink_components(parts[:-1])
            os.makedirs(parent, exist_ok=True)
            if m.isreg():
                src_fh = tf.extractfile(m)
                if src_fh is None:
                    raise RuntimeError("Falha ao ler membro regular do TAR")
                fd, tmp_path = tempfile.mkstemp(prefix=".restore.tmp.", dir=parent)
                try:
                    with os.fdopen(fd, "wb") as out_fh:
                        shutil.copyfileobj(src_fh, out_fh, 65536)
                        out_fh.flush()
                        os.fsync(out_fh.fileno())
                    if os.path.isdir(dst) and not os.path.islink(dst):
                        shutil.rmtree(dst)
                    os.replace(tmp_path, dst)
                except Exception:
                    if os.path.exists(tmp_path):
                        os.unlink(tmp_path)
                    raise
            elif m.issym():
                if os.path.lexists(dst):
                    if os.path.isdir(dst) and not os.path.islink(dst):
                        shutil.rmtree(dst)
                    else:
                        os.unlink(dst)
                os.symlink(m.linkname, dst)
        except Exception as exc:
            failures.append(f"conteudo {dst}: {exc}")

# Restaura BASE_DIR metadados primeiro (sofre ajuste de ACL logo apos)
bm = meta["base_dir"]
try:
    os.chown(base_dir, bm["uid"], bm["gid"], follow_symlinks=False)
    os.chmod(base_dir, bm["mode"])
    for k_b64, v_b64 in bm.get("xattrs", {}).items():
        os.setxattr(base_dir, base64.b64decode(k_b64), base64.b64decode(v_b64), follow_symlinks=False)
except Exception as exc:
    failures.append(f"meta {base_dir}: {exc}")

# Restaura metadados (arquivos/symlinks primeiro, diretorios em ordem reversa de profundidade)
entries = sorted(
    meta["entries"],
    key=lambda e: (0 if e["type"] != "d" else 1, -len(base64.b64decode(e["relpath_b64"]).split(b"/"))),
)
for e in entries:
    rel = base64.b64decode(e["relpath_b64"])
    full = os.path.join(os.fsencode(base_dir), rel)
    try:
        os.chown(full, e["uid"], e["gid"], follow_symlinks=False)
        if e["type"] != "l":
            os.chmod(full, e["mode"])
            os.utime(full, ns=(e["atime_ns"], e["mtime_ns"]))
        for k_b64, v_b64 in e.get("xattrs", {}).items():
            os.setxattr(full, base64.b64decode(k_b64), base64.b64decode(v_b64), follow_symlinks=False)
    except Exception as exc:
        failures.append(f"meta {os.fsdecode(full)}: {exc}")

if failures:
    for f in failures:
        print(f"[ERRO RESTAURACAO] {f}", file=sys.stderr)
    raise SystemExit(1)
PY
  then
    restore_errors=1
  fi

  # 3. Restaura ACLs depois das permissoes basicas
  if [[ -s "${bk_dir}/base-dir.facl" ]]; then
    setfacl --restore="${bk_dir}/base-dir.facl" || {
      echo "[ERRO RESTAURACAO] setfacl falhou em '${base_dir}'." >&2
      restore_errors=1
    }
  fi
  if [[ -s "${bk_dir}/acls.facl" ]]; then
    (cd "$base_dir" && setfacl --restore="${bk_dir}/acls.facl") || {
      echo "[ERRO RESTAURACAO] setfacl falhou na arvore de '${base_dir}'." >&2
      restore_errors=1
    }
  fi

  # 4. Verificacao integral pos-restauracao: conteudo (SHA-256), metadados, symlinks, xattrs e ACLs
  if ! python3 - "$bk_dir" "$base_dir" <<'PY'
import base64, hashlib, json, os, stat, subprocess, sys

bk_dir, base_dir = sys.argv[1:3]
meta = json.load(open(os.path.join(bk_dir, "metadata.json"), "r", encoding="utf-8"))
mismatches = []

def get_xattrs(path_b):
    out = {}
    if hasattr(os, "listxattr"):
        try:
            for k in os.listxattr(path_b, follow_symlinks=False):
                if k in ("system.posix_acl_access", "system.posix_acl_default"):
                    continue
                v = os.getxattr(path_b, k, follow_symlinks=False)
                out[base64.b64encode(k.encode("utf-8", "surrogateescape")).decode("ascii")] = base64.b64encode(v).decode("ascii")
        except OSError as exc:
            out["__ERR__"] = str(exc)
    return out

def sha256_file(path_b):
    h = hashlib.sha256()
    with open(path_b, "rb") as fh:
        while True:
            b = fh.read(65536)
            if not b:
                break
            h.update(b)
    return h.hexdigest()

st_b = os.lstat(base_dir)
bm = meta["base_dir"]
if (st_b.st_uid, st_b.st_gid, stat.S_IMODE(st_b.st_mode)) != (bm["uid"], bm["gid"], bm["mode"]):
    mismatches.append(f"BASE_DIR meta mismatch: got {(st_b.st_uid, st_b.st_gid, oct(stat.S_IMODE(st_b.st_mode)))}")
else:
    print(f"[RESTORE_VERIFY] OK {base_dir}")

for e in meta["entries"]:
    rel = base64.b64decode(e["relpath_b64"])
    rel_s = os.fsdecode(rel)
    full = os.path.join(os.fsencode(base_dir), rel)
    try:
        st = os.lstat(full)
    except OSError as exc:
        mismatches.append(f"ausente {rel_s}: {exc}")
        continue
    etype = "l" if stat.S_ISLNK(st.st_mode) else ("d" if stat.S_ISDIR(st.st_mode) else "f")
    if etype != e["type"]:
        mismatches.append(f"tipo {rel_s}: {etype} != {e['type']}")
        continue
    if (st.st_uid, st.st_gid) != (e["uid"], e["gid"]):
        mismatches.append(f"uid/gid {rel_s}: {(st.st_uid, st.st_gid)} != {(e['uid'], e['gid'])}")
    if e["type"] != "l" and stat.S_IMODE(st.st_mode) != e["mode"]:
        mismatches.append(f"mode {rel_s}: {oct(stat.S_IMODE(st.st_mode))} != {oct(e['mode'])}")
    if e["type"] == "f" and "sha256" in e:
        actual_sha = sha256_file(full)
        if actual_sha != e["sha256"]:
            mismatches.append(f"conteudo sha256 {rel_s}: {actual_sha} != {e['sha256']}")
    if e["type"] == "l" and "link_target_b64" in e:
        actual_link = base64.b64encode(os.readlink(full)).decode("ascii")
        if actual_link != e["link_target_b64"]:
            mismatches.append(f"symlink target {rel_s} divergente")
    actual_xattrs = get_xattrs(full)
    if actual_xattrs != e.get("xattrs", {}):
        mismatches.append(f"xattrs {rel_s}: {actual_xattrs} != {e.get('xattrs', {})}")
    print(f"[RESTORE_VERIFY] CHECKED {rel_s}")

# Confere ACLs de base_dir e entradas contra base-dir.facl / acls.facl (independente de ordem)
def parse_facl_blocks(txt):
    blocks = {}
    cur_lines = []
    cur_file = None
    for raw in txt.splitlines():
        line = raw.strip()
        if not line:
            if cur_file is not None:
                blocks[cur_file] = sorted(l for l in cur_lines if not l.startswith("# flags:"))
                cur_file = None
                cur_lines = []
            continue
        if line.startswith("# file: "):
            cur_file = line[8:]
        cur_lines.append(line)
    if cur_file is not None:
        blocks[cur_file] = sorted(l for l in cur_lines if not l.startswith("# flags:"))
    return blocks

base_facl_expected = parse_facl_blocks(open(os.path.join(bk_dir, "base-dir.facl"), "r", encoding="utf-8").read())
base_facl_actual = parse_facl_blocks(subprocess.check_output(["getfacl", "-p", base_dir], text=True, encoding="utf-8"))
if base_facl_actual != base_facl_expected:
    mismatches.append(f"ACL divergente em {base_dir}")

items = ["docker-compose.yml", ".env"]
for d in ("web", "export", ".deploy-history"):
    if os.path.isdir(os.path.join(base_dir, d)):
        items.append(d)
tree_facl_expected = parse_facl_blocks(open(os.path.join(bk_dir, "acls.facl"), "r", encoding="utf-8").read())
tree_facl_actual = parse_facl_blocks(subprocess.check_output(["getfacl", "-R", "-p", *items], cwd=base_dir, text=True, encoding="utf-8"))
if tree_facl_actual != tree_facl_expected:
    mismatches.append("ACL divergente na arvore restaurada")

if mismatches:
    for m in mismatches:
        print(f"[ERRO VERIFICACAO] {m}", file=sys.stderr)
    raise SystemExit(1)
PY
  then
    restore_errors=1
  fi

  flock -u 9 2>/dev/null || true
  exec 9>&-

  if (( restore_errors != 0 )); then
    echo "[ERRO CRÍTICO] Restauracao apresentou falhas; backup preservado em '${bk_dir}'." >&2
    return 1
  fi
  echo "RESTORE_OK backup=${bk_dir}"
  return 0
}
