#!/usr/bin/env bash

_CO_LIB="${BASH_SOURCE[0]%/*}"; [ "$_CO_LIB" != "${BASH_SOURCE[0]}" ] || _CO_LIB=.
checkout_is=unknown; checkout_said=""; checkout_rc=""

checkout_of() {
  checkout_said="$(bash "$_CO_LIB/checkout-root.sh" "$1" 2>&1)"; checkout_rc=$?
  case "$checkout_rc:$checkout_said" in
    0:/*) checkout_is=found ;;
    1:"checkout-root: "*" not "*"claude-config checkout"*) checkout_is=elsewhere ;;
    *) checkout_is=unknown ;;
  esac
}

checkout_unmeasured() {
  printf 'SUITE-PART-UNMEASURED %s, because %s\n' "$1" "$checkout_said"
}

checkout_unread() {
  printf 'lib/checkout-root.sh did not say whether this is a checkout, exit %s: %s' "$checkout_rc" "$checkout_said"
}
