# Tri de [125], 16/12/2026 — prototype B : le propriétaire est PASSÉ par le shell
# qui arme (lu par `proc_self` AVANT le fork), jamais découvert par le délai.
# Sourcé par les corps des sondes, au-dessus des libs du pack.
now() { perl -MTime::HiRes=time -e 'printf q(%.3f), time'; }

proc_countdown_b() {
  local owner="$1" limit="$2" waited=0 pid
  local PROC_OWNER='' PROC_OWNED=''
  shift 2
  [ -n "$owner" ] || return 1
  proc_owner_take "$owner" || return 1
  while [ "$waited" -lt "$limit" ]; do
    sleep 1
    if proc_owner_gone; then return 1; fi
    for pid in "$@"; do
      kill -0 "$pid" 2>/dev/null || return 1
    done
    waited=$((waited + 1))
  done
  return 0
}

# gate__watchdog recopié à l'identique (gate.sh 4328–4356), sauf le premier
# argument (le propriétaire) et l'appel à proc_countdown_b.
gate__watchdog_b() {
  local owner="$1" limit="$2"
  shift 2
  local pid parent aimed=''
  for pid in "$@"; do
    parent="$(proc_parent_of "$pid")"
    [ -n "$parent" ] || continue
    aimed="$aimed $pid:$parent"
  done
  proc_countdown_b "$owner" "$limit" || return 0
  trap "exit $GATE_WATCHDOG_FIRED" TERM
  for pid in $aimed; do
    parent="${pid#*:}"
    pid="${pid%%:*}"
    [ "$(proc_parent_of "$pid")" = "$parent" ] || continue
    proc_kill_tree "$pid"
  done
  return "$GATE_WATCHDOG_FIRED"
}

# L'enrobage qui ordonne la course au lieu de la subir. HOLD=take : le délai
# entre dans sa prise, l'annonce (`in-take`), puis attend `killed` (écrit par le
# test après le kill -9 du shell armant). HOLD=releve : idem sur le premier
# `proc_parent_of` du chien de garde (le relevé de ses cibles). HOLD=none : la
# prise se fait librement, et `taken` est écrit APRÈS elle — c'est le marqueur
# « écrit par le délai » que le ticket demande.
S="$RALPH_SHIM_STATE"
hold_until_killed() {
  : >"$S/in-$1"
  local n=0
  while [ ! -e "$S/killed" ] && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n + 1)); done
  return 0
}
eval "orig_$(declare -f proc_owner_take)"
proc_owner_take() {
  local rc=0
  [ "$HOLD" != take ] || hold_until_killed take
  orig_proc_owner_take "$@" || rc=$?
  printf 'take    %s rc=%s owned=%s owner=%s\n' "$(now)" "$rc" "$PROC_OWNED" "$PROC_OWNER" >>"$S/trace"
  : >"$S/taken"
  return "$rc"
}
eval "orig_$(declare -f proc_parent_of)"
proc_parent_of() {
  if [ "$HOLD" = releve ] && [ -e "$S/hold-releve" ]; then
    rm -f "$S/hold-releve"
    hold_until_killed releve
  fi
  orig_proc_parent_of "$@"
}
