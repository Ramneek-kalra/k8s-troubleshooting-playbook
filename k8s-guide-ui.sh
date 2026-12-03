#!/usr/bin/env bash
# Dialog / whiptail screens for the same read-only guide and the same runbooks.
# Requires the dialog program, or whiptail when dialog is not installed.
set -o pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [[ ! -f "$ROOT/lib/guide-lib.sh" ]]; then
  echo "Missing $ROOT/lib/guide-lib.sh" >&2
  exit 1
fi
# shellcheck source=lib/guide-lib.sh
source "$ROOT/lib/guide-lib.sh"

DIALOG_BIN=""
DIALOG_KIND=""
DIALOG_OUT="/dev/tty"
UI_CHOICE=""
UI_RC=0

usage() {
  cat <<EOF
Usage:
  ./k8s-guide-ui.sh           Open the dialog or whiptail guide
  ./k8s-guide.sh              Same guide as numbered menus, with no extra packages

dialog is used when it is installed. Otherwise whiptail is used.
Both read runbooks/*.md. A new markdown file is a new menu item on the next launch.
EOF
}

shorten() {
  local s="$1" n="${2:-68}"
  s=$(guide_trim "$s")
  if (( ${#s} > n )); then
    printf '%s...' "${s:0:n}"
  else
    printf '%s' "$s"
  fi
}

ui_safe() {
  local s="$1"
  s="${s//\\/}"
  s="${s//\"/}"
  s="${s//\$/}"
  s="${s//\`/}"
  printf '%s' "$s"
}

pick_dialog() {
  if [[ -n "${GUIDE_DIALOG:-}" ]]; then
    DIALOG_BIN="$GUIDE_DIALOG"
  elif command -v dialog >/dev/null 2>&1; then
    DIALOG_BIN=$(command -v dialog)
  elif command -v whiptail >/dev/null 2>&1; then
    DIALOG_BIN=$(command -v whiptail)
  else
    cat >&2 <<EOF
This screen version needs dialog or whiptail.
Install one of them from the local package repository on the air-gapped server.

The numbered guide needs neither:
  ./k8s-guide.sh
EOF
    return 1
  fi
  case "$(basename "$DIALOG_BIN")" in
    whiptail) DIALOG_KIND="whiptail" ;;
    *) DIALOG_KIND="dialog" ;;
  esac
  if guide_tty_ok; then
    DIALOG_OUT="/dev/tty"
  else
    DIALOG_OUT="/dev/null"
  fi
  return 0
}

ui_size() {
  UI_ROWS=$(tput lines 2>/dev/null || echo 24)
  UI_COLS=$(tput cols 2>/dev/null || echo 80)
  if (( UI_ROWS < 16 )); then
    UI_ROWS=24
  fi
  if (( UI_COLS < 70 )); then
    UI_COLS=80
  fi
}

ui_menu() {
  local title="$1" prompt="$2" cancel="$3"
  shift 3
  local rows cols list_h
  ui_size
  rows=$UI_ROWS
  cols=$UI_COLS
  list_h=$((UI_ROWS - 10))
  if (( list_h < 6 )); then
    list_h=8
  fi
  if (( list_h > 16 )); then
    list_h=16
  fi
  UI_CHOICE=""
  UI_RC=0
  UI_CHOICE=$("$DIALOG_BIN" --title "$title" --ok-label "Open" --cancel-label "$cancel" --menu "$prompt" "$rows" "$cols" "$list_h" "$@" 2>&1 >"$DIALOG_OUT") && UI_RC=0 || UI_RC=$?
  UI_CHOICE=$(guide_trim "$UI_CHOICE")
}

ui_msg() {
  local title="$1" text="$2" rows="${3:-12}" cols="${4:-72}"
  "$DIALOG_BIN" --title "$title" --msgbox "$text" "$rows" "$cols" >"$DIALOG_OUT" 2>"$DIALOG_OUT" || true
}

ui_infobox() {
  "$DIALOG_BIN" --title "Reading the cluster" --infobox "Collecting read-only information. The cluster is not being changed." 8 72 >"$DIALOG_OUT" 2>"$DIALOG_OUT" || true
}

ui_textbox() {
  local file="$1" rows cols
  ui_size
  rows=$((UI_ROWS - 4))
  cols=$((UI_COLS - 4))
  if (( rows < 14 )); then
    rows=20
  fi
  if (( cols < 60 )); then
    cols=76
  fi
  if [[ "$DIALOG_KIND" == "whiptail" ]]; then
    "$DIALOG_BIN" --title "What the guide found" --textbox "$file" "$rows" "$cols" --scrolltext >"$DIALOG_OUT" 2>"$DIALOG_OUT" || true
  else
    "$DIALOG_BIN" --title "What the guide found" --textbox "$file" "$rows" "$cols" >"$DIALOG_OUT" 2>"$DIALOG_OUT" || true
  fi
}

ui_input() {
  local title="$1" prompt="$2" value rc=0
  value=$("$DIALOG_BIN" --title "$title" --ok-label "Use" --cancel-label "Skip" --inputbox "$prompt" 10 72 2>&1 >"$DIALOG_OUT") && rc=0 || rc=$?
  if (( rc != 0 )); then
    printf ''
    return 0
  fi
  printf '%s' "$(guide_trim "$value")"
}

collect_target_ui() {
  local id="$1"
  COLLECTED_NS=""
  COLLECTED_POD=""
  if ! guide_needs_target "$id"; then
    return 0
  fi
  COLLECTED_NS=$(ui_input "One pod" "Namespace. Choose Skip to run the checks that do not need a pod.")
  if [[ -z "$COLLECTED_NS" ]]; then
    return 0
  fi
  COLLECTED_POD=$(ui_input "One pod" "Pod name in ${COLLECTED_NS}. Choose Skip to leave the pod checks out.")
  if [[ -z "$COLLECTED_POD" ]]; then
    COLLECTED_NS=""
    return 0
  fi
  if ! guide_valid_k8s_name "$COLLECTED_NS" || ! guide_valid_k8s_name "$COLLECTED_POD"; then
    ui_msg "Name" "That name was not used. A namespace and pod look like kubeflow and pipeline-abc-123. The other checks will still run." 10 72
    COLLECTED_NS=""
    COLLECTED_POD=""
  fi
}

run_and_show_ui() {
  local id="$1" ns="$2" pod="$3" outfile
  ui_infobox
  outfile=$(guide_new_evidence_path)
  guide_write_report "$id" "$outfile" "$ns" "$pod"
  ui_textbox "$outfile"
}

symptom_loop() {
  local area="$1" i mark item
  local -a items=()
  while true; do
    items=()
    while IFS= read -r i; do
      [[ -z "$i" ]] && continue
      mark=""
      if [[ "${RB_PIN[$i]}" == "true" ]]; then
        mark=" [standard]"
      fi
      item=$(ui_safe "$(shorten "${RB_FOUND[$i]}  ${RB_MENU[$i]}${mark}" 90)")
      items[${#items[@]}]="${RB_ID[$i]}"
      items[${#items[@]}]="$item"
    done < <(guide_indexes_for_area "$area")
    ui_menu "$(guide_label_for_area "$area")" "Newest findings are first. Open one." "Back" "${items[@]}"
    if (( UI_RC != 0 )) || [[ -z "$UI_CHOICE" ]]; then
      return 0
    fi
    collect_target_ui "$UI_CHOICE"
    run_and_show_ui "$UI_CHOICE" "$COLLECTED_NS" "$COLLECTED_POD"
  done
}

interactive_ui() {
  local intro a label count
  local -a items=()
  guide_prepare
  intro="Read-only guide for this Rancher cluster.

It asks what you see, runs a few safe reads, and explains the result.
It does not delete pods, restart services, or change the cluster.

New symptoms are markdown files in runbooks/. They show up the next time this menu is drawn.

$(guide_context_line)"
  ui_msg "Kubernetes guide" "$intro" 16 74

  while true; do
    guide_prepare
    items=()
    items+=("__scan__" "I am not sure. Look around.")
    a=0
    while (( a < ${#AREA_IDS[@]} )); do
      label=$(guide_label_for_area "${AREA_IDS[$a]}")
      count=$(guide_area_count "${AREA_IDS[$a]}")
      items+=("${AREA_IDS[$a]}" "$(ui_safe "$(shorten "${label} - ${count} symptoms, newest first" 90)")")
      a=$((a + 1))
    done
    items+=("__quit__" "Quit")
    ui_menu "Where should we look?" "Choose a group. The words come from the markdown files." "Quit" "${items[@]}"
    if (( UI_RC != 0 )) || [[ "$UI_CHOICE" == "__quit__" || -z "$UI_CHOICE" ]]; then
      return 0
    fi
    if [[ "$UI_CHOICE" == "__scan__" ]]; then
      run_and_show_ui "__scan__" "" ""
      continue
    fi
    symptom_loop "$UI_CHOICE"
  done
}

main() {
  case "${1:-}" in
    -h|--help|help)
      usage
      return 0
      ;;
    "")
      ;;
    *)
      usage >&2
      return 1
      ;;
  esac
  guide_init
  pick_dialog || return 1
  if ! guide_tty_ok && [[ -z "${GUIDE_ASSUME_TTY:-}" ]]; then
    echo "k8s-guide-ui.sh draws on a terminal. From this session, run ./k8s-guide.sh instead." >&2
    return 1
  fi
  interactive_ui
}

main "$@"
