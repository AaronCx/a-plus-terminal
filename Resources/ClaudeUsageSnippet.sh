# a+Terminal usage chip. Writes only the fields named below to ~/.aplusterminal-usage.
# Does nothing when the shell cannot store a text for your script, as on a full disk.
if (: <<APLUS_END
x
APLUS_END
) 2>/dev/null; then
aplus_in=$(cat)
(
  umask 077; d=$HOME/.aplusterminal-usage; p=${CLAUDE_PID:-$PPID}; t=$d/.$p.$$
  [ -d "$d" ] || mkdir "$d"
  [ -f "$d/$p" ] || find "$d" -type f -mtime +1 -exec rm -f {} +
  printf '%s\n' "$aplus_in" | LC_ALL=C sed -n '
    s/"current_usage":{[^{}]*}//;h
    s/.*"five_hour":{[^{}]*"used_percentage":\([0-9.]*\)[,}].*/five_hour \1/p;g
    s/.*"five_hour":{[^{}]*"resets_at":\([0-9]*\)[,}].*/five_hour_resets \1/p;g
    s/.*"seven_day":{[^{}]*"used_percentage":\([0-9.]*\)[,}].*/seven_day \1/p;g
    s/.*"seven_day":{[^{}]*"resets_at":\([0-9]*\)[,}].*/seven_day_resets \1/p;g
    s/.*"context_window":{[^{}]*"used_percentage":\([0-9.]*\)[,}].*/context \1/p;g
    s/.*"cost":{[^{}]*"total_cost_usd":\([0-9.]*\)[,}].*/cost_usd \1/p;g
    s/.*"model":{[^{}]*"display_name":"\([A-Za-z0-9 ._()-]*\)"[,}].*/model \1/p
  ' >"$t" && mv -f "$t" "$d/$p" || rm -f "$t"
) >/dev/null 2>&1 || :
exec <<APLUS_END
$aplus_in
APLUS_END
fi
