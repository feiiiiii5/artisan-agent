# Prints "file:line: form" for each GNU-only sed or awk form in the shell files
# given: a form BSD (macOS) rejects or reads differently. Used by
# gnu-only.test.sh. A trailing "# portable: <why>" opts a command out, on its
# line or on any line it is continued over.
# A sed script quoted over several lines is read to its closing quote, at most
# MAX_SPAN lines on.

BEGIN { MAX_SPAN = 40; COMMAND = "(^|[^A-Za-z0-9_./-]|/bin/)(sed|awk)[[:space:]]" }
FNR == 1 { flush() }
!count && /^[[:space:]]*#/ { next }
{
  count++
  line[count] = $0
  at[count] = FNR
  file = FILENAME
  if (/\\$/ || (count < MAX_SPAN && open_sed())) next
  flush()
}
END { flush() }

# Joins the lines held into text; start[i] is where line i begins in it.
function join(    i) {
  text = ""
  for (i = 1; i <= count; i++) {
    start[i] = length(text) + 1
    if (line[i] ~ /\\$/) text = text substr(line[i], 1, length(line[i]) - 1)
    else text = text line[i] "\n"
  }
}

# The position after the next sed or awk command name at or after pos, or 0.
function next_command(pos) {
  if (!match(substr(text, pos), COMMAND)) return 0
  return pos + RSTART + RLENGTH - 1
}

function line_of(pos,    i) {
  for (i = count; i > 1 && start[i] > pos; i--) ;
  return i
}

# Whether a sed command in the lines held ends inside a quoted word.
function open_sed(    pos) {
  join()
  for (pos = next_command(1); pos; pos = next_command(pos)) {
    read_words(substr(text, pos))
    if (unclosed && substr(text, pos - 4, 3) == "sed") return 1
  }
  return 0
}

# Whether a line from first to last, or one continuing it, opts out.
function opted_out(first, last,    i) {
  while (last < count && line[last] ~ /\\$/) last++
  for (i = first; i <= last; i++)
    if (line[i] ~ /#[[:space:]]*portable:[[:space:]]*[^[:space:]]/) return 1
  return 0
}

function flush(    pos, first) {
  join()
  if (count)
    for (pos = next_command(1); pos; pos = next_command(pos)) {
      first = line_of(pos - 4)
      read_words(substr(text, pos))
      if (opted_out(first, line_of(pos + used - 1))) continue
      if (substr(text, pos - 4, 3) == "sed") check_sed(file ":" at[first])
      else check_awk(file ":" at[first])
    }
  count = 0
}

# The words of the command whose name precedes s, up to the first unquoted
# operator or comment: word[1..words] as written, expands[k] set when word k
# holds a substitution or variable outside single quotes.
function read_words(s,    i, n, c, quote, w, dollar) {
  words = 0
  unclosed = 0
  n = used = length(s)
  i = 1
  while (i <= n) {
    while (substr(s, i, 1) ~ /[[:space:]]/) i++
    if (i > n || substr(s, i, 1) ~ /[|;&<>()#`]/) { used = i; return }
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
    unclosed = quote != ""
    word[++words] = w
    expands[words] = dollar
  }
}

function check_sed(where,    k, extended, bare, script) {
  for (k = 1; k <= words; k++)
    if (word[k] ~ /^-[A-Za-z]*[Er]/ && word[k] !~ /^-[A-Za-z]*i.*[Er]/ || word[k] == "--regexp-extended") extended = 1
  for (k = 1; k <= words; k++) {
    if (word[k] ~ /^--in-place/ || (word[k] ~ /^-[nEr]*i(''|"")$/ ||
        word[k] ~ /^-[nEr]*i$/ && word[k + 1] != "''" && word[k + 1] != "\"\""))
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
