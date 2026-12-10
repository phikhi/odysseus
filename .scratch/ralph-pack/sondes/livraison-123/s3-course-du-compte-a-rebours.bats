# Livraison de [123], 10/12/2026 — trouvaille hors sujet, ouverte en [125].
# Rejoue test/proc.bats « a deadline gives up the moment the shell that armed it
# is gone » en datant la prise du propriétaire et le kill -9 (proc_owner_take
# recopié tel quel, avec deux lignes de trace). Microbats n'imprime que sur
# échec : la sonde finit par `false`.
#
#   bash test/run.sh .scratch/ralph-pack/sondes/livraison-123/s3-course-du-compte-a-rebours.bats
load /Users/philippekhill/Sites/odysseus/test/helpers/harness
load /Users/philippekhill/Sites/odysseus/test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }

@test "sonde : quand le propriétaire est-il pris ?" {
  pack_run_bg '
    proc_owner_take() {
      printf "take start %s\n" "$(perl -MTime::HiRes=time -e "printf q(%.3f), time")" >>"$RALPH_SHIM_STATE/trace"
      proc_self
      PROC_OWNED="$PROC_SELF"
      [ -n "$PROC_OWNED" ] || return 1
      PROC_OWNER="${1:-$(proc_parent_of "$PROC_OWNED")}"
      printf "take done %s owned=%s owner=%s\n" "$(perl -MTime::HiRes=time -e "printf q(%.3f), time")" "$PROC_OWNED" "$PROC_OWNER" >>"$RALPH_SHIM_STATE/trace"
      [ -n "$PROC_OWNER" ] && [ "$PROC_OWNER" != 0 ] || return 1
      if proc_owner_gone; then return 1; fi
      return 0
    }
    ( rc=0
      proc_countdown 30 || rc=$?
      printf "%s\n" "$rc" >"$RALPH_SHIM_STATE/countdown.rc" ) &
    : >"$RALPH_SHIM_STATE/armed"
    wait
  '
  wait_for_file "$SHIM_STATE/armed" 200 || fail "jamais armé"
  printf "kill %s parent=%s\n" "$(perl -MTime::HiRes=time -e 'printf q(%.3f), time')" "$PACK_BG_PID" >>"$SHIM_STATE/trace"
  kill -9 "$PACK_BG_PID"
  wait "$PACK_BG_PID" 2>/dev/null || true
  PACK_BG_PID=""
  wait_for_file "$SHIM_STATE/countdown.rc" 200 || printf 'pas revenu en 20 s\n'
  cat "$SHIM_STATE/trace"
  printf 'rc=%s\n' "$(cat "$SHIM_STATE/countdown.rc" 2>/dev/null)"
  false
}
