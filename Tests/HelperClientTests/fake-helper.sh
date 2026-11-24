# Stands in for the helper (node cli.js) in HelperClientTests, run by /bin/sh in node's place. Each request line read
# on stdin is answered by the next step of the plan file named by FAKE_HELPER_PLAN. Every fake a test starts shares
# the plan's step counter, <plan>.step, and records each request it reads as "<pid> <name>" in <plan>.read.
#
# A step is a response line, its @ID@ replaced by the request's id, or one of:
#   delay <seconds> <step>       the step, after a pause
#   hold <step>                  the step; then, once its input ends, it waits for <plan>.release (at most 10 s)
#   close-output <step>          the step; then, once its input ends, its stdout and stderr are closed before any hold
#   last <step>                  closes its input, so nothing written after can reach it, and does the step; it then
#                                exits as its input's end says, after any hold
#   split <response>             its first 10 characters, a 0.5 s pause, then the rest
#   hang                         no answer; it ends on terminate (and by itself after 30 s)
#   hang-with-output-closed      no answer, its stdout and stderr closed at once, and terminate ignored: only a kill
#                                ends it (and by itself after 30 s)
#   hang-past-terminate          ignores terminate, and its child, which ignores it too, holds stdout for 5 s
#   die                          exits without answering
#   die-leaving-child            exits without answering, leaving a child that holds its stdout for 5 s
#
# POSIX sh only (the Mac's /bin/sh is bash 3.2 in POSIX mode, the box's is dash), and tools by their absolute paths.
# Nothing here writes a request line anywhere: the authenticate request carries the password.

plan="$FAKE_HELPER_PLAN"
held=""
output_closed_at_end=""

with_id() {
    printf '%s\n' "$1" | /usr/bin/sed "s/@ID@/$id/g"
}

act() {
    case "$1" in
        "")
            printf 'fake helper: the plan has no step %s, so unknown\n' "$step" >&2
            with_id '{"id":"@ID@","ok":false,"error":"unknown"}'
            ;;
        "delay "*)
            rest=${1#delay }
            /bin/sleep "${rest%% *}"
            act "${rest#* }"
            ;;
        "hold "*)
            held=yes
            act "${1#hold }"
            ;;
        "close-output "*)
            output_closed_at_end=yes
            act "${1#close-output }"
            ;;
        "last "*)
            # From /dev/null, its read loop ends at EOF, quietly.
            exec 0</dev/null
            act "${1#last }"
            ;;
        "split "*)
            response=$(with_id "${1#split }")
            printf '%s' "$(printf '%s\n' "$response" | /usr/bin/cut -c1-10)"
            /bin/sleep 0.5
            printf '%s\n' "$(printf '%s\n' "$response" | /usr/bin/cut -c11-)"
            ;;
        hang)
            exec /bin/sleep 30
            ;;
        hang-with-output-closed)
            # Ignored here, terminate stays ignored across the exec.
            trap '' TERM
            exec /bin/sleep 30 >/dev/null 2>&1  # allowed: closing its stdout and stderr is the step
            ;;
        hang-past-terminate)
            # An ignored signal stays ignored in a child, so only a kill of this shell ends it, and the child's copy of
            # stdout stays open until its sleep ends.
            trap '' TERM
            /bin/sleep 5
            exit 0
            ;;
        die)
            exit 3
            ;;
        die-leaving-child)
            /bin/sleep 5 &
            exit 3
            ;;
        *)
            with_id "$1"
            ;;
    esac
}

while IFS= read -r line; do
    # Anywhere in the line: the encoder's key order is not fixed.
    id=$(printf '%s\n' "$line" | /usr/bin/sed -n 's/.*"id":"\([^"]*\)".*/\1/p')
    name=$(printf '%s\n' "$line" | /usr/bin/sed -n 's/.*"name":"\([^"]*\)".*/\1/p')
    printf '%s %s\n' "$$" "$name" >> "$plan.read"

    step=0
    if [ -f "$plan.step" ]; then step=$(/bin/cat "$plan.step"); fi
    step=$((step + 1))
    printf '%s\n' "$step" > "$plan.step"
    act "$(/usr/bin/sed -n "${step}p" "$plan")"
done

if [ -n "$output_closed_at_end" ]; then exec >/dev/null 2>&1; fi
if [ -n "$held" ]; then
    waited=0
    while [ ! -f "$plan.release" ] && [ "$waited" -lt 100 ]; do
        /bin/sleep 0.1
        waited=$((waited + 1))
    done
fi
# The helper closes its browser once its stdin ends.
/bin/sleep 0.5
