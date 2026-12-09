#!/bin/sh
set -eu

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

run_publish() {
  base="$1"
  tmp="$2"
  stg="$3"
  tok="$4"
  hook_type="${5:-none}"
  sroot="${base}/.staging"

  if [ -L "$base" ] || [ ! -d "$base" ]; then return 49; fi
  canon_base="$(cd -P "$base" 2>/dev/null && pwd -P)" || return 49
  [ -n "$canon_base" ] || return 49
  if [ ! -e "$sroot" ] && [ ! -L "$sroot" ]; then
    mkdir "$sroot" || return 49
  fi
  if [ -L "$sroot" ] || [ ! -d "$sroot" ]; then return 49; fi
  canon_sroot="$(cd -P "$sroot" 2>/dev/null && pwd -P)" || return 49
  [ "$canon_sroot" = "${canon_base}/.staging" ] || return 49
  if [ -e "$tmp" ] || [ -L "$tmp" ]; then return 41; fi
  if [ -e "$stg" ] || [ -L "$stg" ]; then return 42; fi
  mkdir "$tmp" || return 41
  (umask 077 && printf '%s\n' "$tok" > "${tmp}/.deploy-owner") || return 47

  # Simulação determinística de corrida exatamente entre verificação e publicação
  case "$hook_type" in
    empty_dir) mkdir "$stg" ;;
    nonempty_dir) mkdir "$stg" && printf 'keep\n' > "${stg}/keep.txt" ;;
    reg_file) printf 'keep_file\n' > "$stg" ;;
    symlink) printf 'ext_sym\n' > "${base}/ext_sym_tgt"; ln -s "${base}/ext_sym_tgt" "$stg" ;;
  esac

  if mv -nT -- "$tmp" "$stg"; then
    rc_pub=0
  else
    rc_pub=$?
  fi
  if [ -e "$tmp" ] || [ -L "$tmp" ]; then return 42; fi
  [ "$rc_pub" -eq 0 ] || return 48
  if [ ! -d "$stg" ] || [ -L "$stg" ] || [ ! -f "${stg}/.deploy-owner" ] || [ -L "${stg}/.deploy-owner" ]; then return 48; fi
  [ "$(cat "${stg}/.deploy-owner" 2>/dev/null || true)" = "$tok" ] || return 48
  return 0
}

run_cleanup() {
  base="$1"
  clean_path="$2"
  tok="$3"
  sroot="${base}/.staging"
  if [ -L "$base" ] || [ ! -d "$base" ]; then return 49; fi
  canon_base="$(cd -P "$base" 2>/dev/null && pwd -P)" || return 49
  if [ -L "$sroot" ] || [ ! -d "$sroot" ]; then return 49; fi
  canon_sroot="$(cd -P "$sroot" 2>/dev/null && pwd -P)" || return 49
  [ "$canon_sroot" = "${canon_base}/.staging" ] || return 49
  [ -e "$clean_path" ] || [ -L "$clean_path" ] || return 0
  [ -d "$clean_path" ] && [ ! -L "$clean_path" ] || return 43
  owner_file="${clean_path}/.deploy-owner"
  [ -f "$owner_file" ] && [ ! -L "$owner_file" ] || return 44
  actual="$(cat "$owner_file" 2>/dev/null || true)"
  [ "$actual" = "$tok" ] || return 45
  rm -rf -- "$clean_path"
}

# 1. Corrida: diretório vazio concorrente
B1="$T/b1"; mkdir -p "$B1/.staging"
set +e; run_publish "$B1" "$B1/.staging/.tmp-1" "$B1/.staging/run-1" "tok1" "empty_dir"; rc=$?; set -e
[ "$rc" -eq 42 ] && [ -d "$B1/.staging/run-1" ] && [ -z "$(ls -A "$B1/.staging/run-1")" ]
run_cleanup "$B1" "$B1/.staging/.tmp-1" "tok1"
[ ! -e "$B1/.staging/.tmp-1" ] && [ -d "$B1/.staging/run-1" ]
echo "LINUX_PASS_R13_3_RACE_EMPTY_DIR"

# 2. Corrida: diretório não vazio concorrente
B2="$T/b2"; mkdir -p "$B2/.staging"
set +e; run_publish "$B2" "$B2/.staging/.tmp-2" "$B2/.staging/run-2" "tok2" "nonempty_dir"; rc=$?; set -e
[ "$rc" -eq 42 ] && [ "$(cat "$B2/.staging/run-2/keep.txt")" = "keep" ]
run_cleanup "$B2" "$B2/.staging/.tmp-2" "tok2"
[ ! -e "$B2/.staging/.tmp-2" ] && [ -f "$B2/.staging/run-2/keep.txt" ]
echo "LINUX_PASS_R13_3_RACE_NONEMPTY_DIR"

# 3. Corrida: arquivo regular concorrente
B3="$T/b3"; mkdir -p "$B3/.staging"
set +e; run_publish "$B3" "$B3/.staging/.tmp-3" "$B3/.staging/run-3" "tok3" "reg_file"; rc=$?; set -e
[ "$rc" -eq 42 ] && [ -f "$B3/.staging/run-3" ] && [ "$(cat "$B3/.staging/run-3")" = "keep_file" ]
run_cleanup "$B3" "$B3/.staging/.tmp-3" "tok3"
[ ! -e "$B3/.staging/.tmp-3" ] && [ -f "$B3/.staging/run-3" ]
echo "LINUX_PASS_R13_3_RACE_REGULAR_FILE"

# 4. Corrida: symlink concorrente
B4="$T/b4"; mkdir -p "$B4/.staging"
set +e; run_publish "$B4" "$B4/.staging/.tmp-4" "$B4/.staging/run-4" "tok4" "symlink"; rc=$?; set -e
[ "$rc" -eq 42 ] && [ -L "$B4/.staging/run-4" ] && [ "$(cat "$B4/ext_sym_tgt")" = "ext_sym" ]
run_cleanup "$B4" "$B4/.staging/.tmp-4" "tok4"
[ ! -e "$B4/.staging/.tmp-4" ] && [ -L "$B4/.staging/run-4" ]
echo "LINUX_PASS_R13_3_RACE_SYMLINK"

# 5. Publicação normal sem concorrência
B5="$T/b5"; mkdir -p "$B5/.staging"
run_publish "$B5" "$B5/.staging/.tmp-5" "$B5/.staging/run-5" "tok5" "none"
[ ! -e "$B5/.staging/.tmp-5" ] && [ -d "$B5/.staging/run-5" ] && [ "$(cat "$B5/.staging/run-5/.deploy-owner")" = "tok5" ]
echo "LINUX_PASS_R13_3_NORMAL_PUBLICATION"

# 6. Contenção: .staging ausente -> criado; symlink externo -> rejeitado; dangling -> rejeitado; troca -> cleanup rejeita
B6="$T/b6"; mkdir -p "$B6"
run_publish "$B6" "$B6/.staging/.tmp-6" "$B6/.staging/run-6" "tok6" "none"
[ -d "$B6/.staging" ] && [ ! -L "$B6/.staging" ]
echo "LINUX_PASS_R13_3_SROOT_ABSENT_CREATED"

B7="$T/b7"; mkdir -p "$B7" "$T/ext7"; printf 'safe\n' > "$T/ext7/safe.txt"
ln -s "$T/ext7" "$B7/.staging"
set +e; run_publish "$B7" "$B7/.staging/.tmp-7" "$B7/.staging/run-7" "tok7" "none"; rc=$?; set -e
[ "$rc" -eq 49 ] && [ "$(ls -A "$T/ext7")" = "safe.txt" ]
echo "LINUX_PASS_R13_3_SROOT_SYMLINK_EXTERNAL_REJECTED"

B8="$T/b8"; mkdir -p "$B8"
ln -s "$T/nonexistent8" "$B8/.staging"
set +e; run_publish "$B8" "$B8/.staging/.tmp-8" "$B8/.staging/run-8" "tok8" "none"; rc=$?; set -e
[ "$rc" -eq 49 ] && [ ! -e "$T/nonexistent8" ]
echo "LINUX_PASS_R13_3_SROOT_SYMLINK_DANGLING_REJECTED"

B9="$T/b9"; mkdir -p "$B9" "$T/ext9"; printf 'safe9\n' > "$T/ext9/safe.txt"
run_publish "$B9" "$B9/.staging/.tmp-9" "$B9/.staging/run-9" "tok9" "none"
rm -rf "$B9/.staging" && ln -s "$T/ext9" "$B9/.staging"
set +e; run_cleanup "$B9" "$B9/.staging/run-9" "tok9"; rc=$?; set -e
[ "$rc" -eq 49 ] && [ -f "$T/ext9/safe.txt" ]
echo "LINUX_PASS_R13_3_SROOT_SWAP_BEFORE_CLEANUP_REJECTED"

echo "ALL_R13_3_LINUX_STAGING_PUBLISH_TESTS_COMPLETED"
