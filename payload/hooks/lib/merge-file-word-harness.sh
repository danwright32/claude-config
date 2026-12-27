#!/usr/bin/env bash

mfw_world() {
mpr_make_feat
mpr_make_nopy
mpr_gates
script "$FEAT/push.sh" <<'EOF'
git push origin HEAD:main
EOF
script "$FEAT/plain.sh" <<'EOF'
echo building
EOF

unread() {
  local command="$1" sentence_holds="$2" what="$3"
  if ! mt_is_pr_merge "$command" "$FEAT"; then fail "$what: mt_is_pr_merge did not refuse it: $command"; return; fi
  if ! mt_runs_merge "$command" "$FEAT"; then fail "$what: mt_runs_merge did not refuse it: $command"; return; fi
  if ! mt_api_merge_untold "$command"; then fail "$what: mt_api_merge_untold let it through: $command"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$what: the route was [$MT_API_ROUTE], not untold: $command"; return; fi
  if holds "$MT_API_WHY" "$sentence_holds"; then pass; else fail "$what: the sentence does not say [$sentence_holds]: $MT_API_WHY"; fi
}
WORD='a word written =(...)'
INPUT='on its input'
UNTRIED='than every reading of them is made for'
MANY='cat ${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)} ${f:-=(f)}'
FIVE=': ${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)}'
}
