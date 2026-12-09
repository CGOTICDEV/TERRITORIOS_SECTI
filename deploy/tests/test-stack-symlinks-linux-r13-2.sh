#!/bin/sh
set -eu

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# Implementação POSIX equivalente às guardas de validate_stack_file_target + replace_stack_file_atomic (mv -fT --)
validate_stack_target() {
  hist_dir="$1"
  stack_file="$2"
  [ ! -L "$hist_dir" ] && [ -d "$hist_dir" ] || return 1
  [ ! -L "$stack_file" ] || return 1
  if [ -e "$stack_file" ] && [ ! -f "$stack_file" ]; then
    return 1
  fi
  return 0
}

replace_stack_atomic() {
  hist_dir="$1"
  stack_file="$2"
  src_tmp="$3"
  if ! validate_stack_target "$hist_dir" "$stack_file"; then
    rm -f "$src_tmp"
    return 1
  fi
  if ! mv -fT -- "$src_tmp" "$stack_file" 2>/dev/null; then
    rm -f "$src_tmp"
    return 1
  fi
  [ ! -L "$stack_file" ] && [ -f "$stack_file" ] || return 1
  return 0
}

append_stack_op() {
  hist_dir="$1"
  stack_file="$2"
  entry="$3"
  validate_stack_target "$hist_dir" "$stack_file" || return 1
  tmp="$(mktemp "$hist_dir/app.XXXXXX")"
  if [ -f "$stack_file" ]; then
    cat "$stack_file" > "$tmp"
  fi
  printf '%s\n' "$entry" >> "$tmp"
  replace_stack_atomic "$hist_dir" "$stack_file" "$tmp"
}

pop_stack_op() {
  hist_dir="$1"
  stack_file="$2"
  validate_stack_target "$hist_dir" "$stack_file" || return 1
  [ -f "$stack_file" ] && [ -s "$stack_file" ] || return 1
  tmp="$(mktemp "$hist_dir/pop.XXXXXX")"
  total="$(wc -l < "$stack_file" | tr -d '[:space:]')"
  awk -v n="$total" 'NR < n' "$stack_file" > "$tmp"
  replace_stack_atomic "$hist_dir" "$stack_file" "$tmp"
}

restore_stack_op() {
  hist_dir="$1"
  stack_file="$2"
  bak_file="$3"
  validate_stack_target "$hist_dir" "$stack_file" || return 1
  tmp="$(mktemp "$hist_dir/res.XXXXXX")"
  cp -p "$bak_file" "$tmp"
  replace_stack_atomic "$hist_dir" "$stack_file" "$tmp"
}

assert_all_three_reject_and_target_intact() {
  case_name="$1"
  hist_dir="$2"
  stack_file="$3"
  target_file="$4"
  expected_target_content="$5"

  printf '20261203-120001-000-deadbeef|web|t0|t1|e0|e1\n' > "$hist_dir/bak_entry"

  if append_stack_op "$hist_dir" "$stack_file" "20261203-120002-000-deadbeef|web|t1|t2|e0|e1" 2>/dev/null; then
    echo "FAIL_${case_name}_APPEND_ACCEPTED_SYMLINK"
    exit 1
  fi
  if pop_stack_op "$hist_dir" "$stack_file" 2>/dev/null; then
    echo "FAIL_${case_name}_POP_ACCEPTED_SYMLINK"
    exit 1
  fi
  if restore_stack_op "$hist_dir" "$stack_file" "$hist_dir/bak_entry" 2>/dev/null; then
    echo "FAIL_${case_name}_RESTORE_ACCEPTED_SYMLINK"
    exit 1
  fi

  [ -L "$stack_file" ] || { echo "FAIL_${case_name}_SYMLINK_REMOVED"; exit 1; }
  if [ -n "$target_file" ]; then
    actual="$(cat "$target_file")"
    [ "$actual" = "$expected_target_content" ] || { echo "FAIL_${case_name}_TARGET_MODIFIED"; exit 1; }
  fi
  echo "PASS_LINUX_${case_name}"
}

NL="$(printf '\nX')"
NL="${NL%X}"

# 1. Symlink normal
H1="$T/c1"; mkdir -p "$H1"
printf 'INTACT_NORMAL\n' > "$H1/target.txt"
ln -s "$H1/target.txt" "$H1/deploy_stack.log"
assert_all_three_reject_and_target_intact "SYMLINK_NORMAL" "$H1" "$H1/deploy_stack.log" "$H1/target.txt" "INTACT_NORMAL"

# 2. Symlink dangling
H2="$T/c2"; mkdir -p "$H2"
ln -s "$H2/does_not_exist.txt" "$H2/deploy_stack.log"
assert_all_three_reject_and_target_intact "SYMLINK_DANGLING" "$H2" "$H2/deploy_stack.log" "" ""

# 3. Symlink com espaços no nome
H3="$T/c3"; mkdir -p "$H3"
printf 'INTACT_NAME_SPACES\n' > "$H3/target.txt"
ln -s "$H3/target.txt" "$H3/stack link with spaces.log"
assert_all_three_reject_and_target_intact "SYMLINK_NAME_SPACES" "$H3" "$H3/stack link with spaces.log" "$H3/target.txt" "INTACT_NAME_SPACES"

# 4. Destino com espaços
H4="$T/c4"; mkdir -p "$H4"
printf 'INTACT_TARGET_SPACES\n' > "$H4/target with spaces.txt"
ln -s "$H4/target with spaces.txt" "$H4/deploy_stack.log"
assert_all_three_reject_and_target_intact "SYMLINK_TARGET_SPACES" "$H4" "$H4/deploy_stack.log" "$H4/target with spaces.txt" "INTACT_TARGET_SPACES"

# 5. Nomes e destinos com novas linhas (\n)
H5="$T/c5"; mkdir -p "$H5"
t_nl="$H5/target with${NL}newline.txt"
s_nl="$H5/stack link with${NL}newline.log"
printf 'INTACT_NEWLINES\n' > "$t_nl"
ln -s "$t_nl" "$s_nl"
assert_all_three_reject_and_target_intact "SYMLINK_NAME_AND_TARGET_NEWLINES" "$H5" "$s_nl" "$t_nl" "INTACT_NEWLINES"

echo "ALL_R13_2_LINUX_STACK_SYMLINK_TESTS_COMPLETED"
