#!/bin/bash
# Backend for the Screens bar widget. Reads DDC brightness through Omarchy's
# own display helper and keeps the night-light temperature in Arrange's state
# file so the app and the bar agree.

set -u

state_dir="${XDG_CONFIG_HOME:-$HOME/.config}/arrange"
state_file="$state_dir/warmth"
action="${1:-status}"

case "$action" in
  status)
    # One JSON object for the panel: every enabled display with whatever DDC
    # brightness it reports, plus the warmth last set by Arrange.
    monitors='[]'
    while IFS=$'\t' read -r name model; do
      [ -n "$name" ] || continue
      percent=$(timeout 2 omarchy-brightness-display --no-osd --monitor "$name" 2>/dev/null | tr -dc '0-9')
      [ -n "$percent" ] || percent=null
      monitors=$(printf '%s' "$monitors" | jq -c \
        --arg name "$name" --arg model "$model" --argjson brightness "$percent" \
        '. + [{name:$name, model:$model, brightness:$brightness}]')
    done < <(hyprctl monitors -j | jq -r '.[] | select(.disabled != true) | "\(.name)\t\(.model // .description // "")"')

    warmth=6500
    if pgrep -x hyprsunset >/dev/null 2>&1 && [ -r "$state_file" ]; then
      stored=$(tr -dc '0-9' <"$state_file")
      if [ -n "$stored" ] && [ "$stored" -ge 2500 ] && [ "$stored" -le 6500 ]; then
        warmth=$stored
      fi
    fi

    jq -cn --argjson monitors "$monitors" --argjson warmth "$warmth" \
      '{monitors:$monitors, warmth:$warmth}'
    ;;

  brightness)
    name="${2:-}"
    percent="${3:-}"
    [ -n "$name" ] || exit 1
    [[ "$percent" =~ ^[0-9]+$ ]] || exit 1
    (( percent < 0 )) && percent=0
    (( percent > 100 )) && percent=100
    timeout 3 omarchy-brightness-display --no-osd --monitor "$name" "$percent%" >/dev/null 2>&1
    ;;

  warmth)
    kelvin="${2:-6500}"
    [[ "$kelvin" =~ ^[0-9]+$ ]] || kelvin=6500
    (( kelvin < 2500 )) && kelvin=2500
    (( kelvin > 6500 )) && kelvin=6500
    (( kelvin >= 6400 )) && kelvin=6500

    mkdir -p "$state_dir"

    if (( kelvin >= 6500 )); then
      hyprctl hyprsunset identity >/dev/null 2>&1 || true
      printf '%s' "$kelvin" >"$state_file"
      exit 0
    fi

    if ! pgrep -x hyprsunset >/dev/null 2>&1; then
      setsid uwsm-app -- hyprsunset >/dev/null 2>&1 &
    fi

    # A freshly started hyprsunset applies its own profile at the end of
    # startup, so resend until the temperature sticks.
    for _ in $(seq 1 20); do
      hyprctl hyprsunset temperature "$kelvin" >/dev/null 2>&1 && break
      sleep 0.2
    done
    sleep 0.3
    hyprctl hyprsunset temperature "$kelvin" >/dev/null 2>&1 || true
    printf '%s' "$kelvin" >"$state_file"
    ;;

  *)
    exit 1
    ;;
esac
