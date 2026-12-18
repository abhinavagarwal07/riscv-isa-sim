# Report a config.h macro that is tested before config.h is included.
#
# Input: config.h, then the output of `g++ -E -dU` for one source file.
# Variable: tu, the source file's name, for messages.
#
# GCC's -dU prints "#undef M" where M is tested while it is undefined.
#  - If config.h enables M (#define M), any such test came too early.
#  - If config.h only mentions M as "/* #undef M */" (a disabled option), M is
#    legitimately undefined once config.h is included, so only a test before
#    that point counts.
# The header named in a message is approximate: -dU prints its lines late.

# First file, config.h: record the macros it mentions and the ones it enables.
NR == FNR {
  for (i = 1; i < NF; i++) {
    if ($i ~ /^#?(define|undef)$/) {
      mentioned[$(i + 1)] = 1
      if ($i == "#define") enabled[$(i + 1)] = 1
    }
  }
  next
}

# Second file, -dU output. A line marker looks like:  # 12 "path/to/file.h" 1
$1 == "#" && $2 ~ /^[0-9]+$/ {
  header = $3
  if ($3 ~ /(^"|\/)config\.h"$/) config_h_included = 1
  next
}

# "#undef M": M was tested while undefined.
$1 == "#undef" {
  m = $2
  if (m in enabled || (!config_h_included && m in mentioned)) {
    printf "%s: %s tests %s before config.h is included; include config.h first\n", tu, header, m
    bad = 1
  }
}

END { exit bad }
