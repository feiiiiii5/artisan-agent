# Prints "file:line: form" for each GNU-only sed or awk form in the shell files
# given: a form BSD (macOS) rejects or reads differently. Used by
# gnu-only.test.sh. A trailing "# portable: <why>" opts a command out, on its
# line or on any line it is continued over.
# Reads commands off one logical line: the later lines of a multi-line quoted
# sed script are not seen.

FNR == 1 { flush() }
!count && /^[[:space:]]*#/ { next }
{
  count++
  line[count] = $0
  at[count] = FNR
  file = FILENAME
  if (/\\$/) next
  flush()
}
END { flush() }

function flush(    i, text, start, pos, optout) {
  for (i = 1; i <= count; i++) {
    if (line[i] ~ /#[[:space:]]*portable:[[:space:]]*[^[:space:]]/) optout = 1
    start[i] = length(text) + 1
    text = text (i < count ? substr(line[i], 1, length(line[i]) - 1) : line[i])
  }
  if (count && !optout) {
    pos = 1
    while (match(substr(text, pos), /(^|[^A-Za-z0-9_.\/-])(sed|awk)[[:space:]]/)) {
      pos += RSTART + RLENGTH - 1
      for (i = count; i > 1 && start[i] > pos - 4; i--) ;
      read_words(substr(text, pos))
      if (substr(text, pos - 4, 3) == "sed") check_sed(file ":" at[i])
      else check_awk(file ":" at[i])
    }
  }
  count = 0
}

# The words of the command whose name precedes s, up to the first unquoted
# operator or comment: word[1..words] as written, expands[k] set when word k
# holds a substitution or variable outside single quotes.
function read_words(s,    i, n, c, quote, w, dollar) {
  words = 0
  n = length(s)
  i = 1
  while (i <= n) {
    while (substr(s, i, 1) ~ /[[:space:]]/) i++
    if (i > n || substr(s, i, 1) ~ /[|;&<>()#`]/) return
    w = ""; quote = ""; dollar = 0
    for (; i <= n; i++) {
      c = substr(s, i, 1)
      if (quote == "") {
        if (c ~ /[[:space:]|;&<>()]/) break
        if (c == "`" && w !~ /=$/) break
      }
      if (quote != "'" && (c == "`" || (c == "$" && substr(s, i + 1, 1) ~ /[A-Za-z0-9_{(@*#?]/))) dollar = 1
      if (c == "\\" && quote != "'") { w = w c substr(s, ++i, 1); continue }
      if (quote == "" && (c == "'" || c == "\"")) quote = c
      else if (c == quote) quote = ""
      w = w c
      # An unquoted $( opens a substitution: it belongs to this word.
      if (quote == "" && c == "$" && substr(s, i + 1, 1) == "(") w = w substr(s, ++i, 1)
    }
    word[++words] = w
    expands[words] = dollar
  }
}

function check_sed(where,    k, extended, bare, script) {
  for (k = 1; k <= words; k++)
    if (word[k] ~ /^-[A-Za-z]*[Er]/ && word[k] !~ /^-[A-Za-z]*i.*[Er]/ || word[k] == "--regexp-extended") extended = 1
  for (k = 1; k <= words; k++) {
    if (word[k] ~ /^--in-place/ || (word[k] ~ /^-[nEr]*i$/ && word[k + 1] != "''" && word[k + 1] != "\"\""))
      bare = 1
    if (!extended && word[k] ~ /\\[|+?]/) script = 1
  }
  if (bare) print where ": sed -i with no suffix (use -i.bak, then rm the .bak)"
  if (script) print where ": \\| \\+ or \\? in a basic sed expression (use sed -E with | + ?)"
}

function check_awk(where,    k, value) {
  for (k = 1; k <= words; k++) {
    if (word[k] == "-v") value = k + 1
    else if (word[k] ~ /^-v./) value = k
    else continue
    if (value <= words && expands[value]) {
      print where ": awk -v from a substitution or variable (pass it through ENVIRON)"
      return
    }
  }
}
