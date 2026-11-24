# Stands in for the helper (node cli.js) in HelperClientTests, run by /bin/sh in node's place. Each request line read
# on stdin is answered by the next step of the plan file named by FAKE_HELPER_PLAN. Every fake a test starts shares
# the plan's step counter, <plan>.step, and records each request it reads as "<pid> <name>" in <plan>.read.
#
# A step is a response line, its @ID@ replaced by the request's id, or one of:
#   delay <seconds> <response>   the response, after a pause
#   split <response>             its first 10 characters, a 0.5 s pause, then the rest
#   hang                         no answer; it ends on terminate (and by itself after 30 s)
#   hang-past-terminate          ignores terminate, and its child, which ignores it too, holds stdout for 5 s
#   die                          exits without answering
#
# POSIX sh only (the Mac's /bin/sh is bash 3.2 in POSIX mode, the box's is dash), and tools by their absolute paths.
# Nothing here writes a request line anywhere: the authenticate request carries the password.

plan="$FAKE_HELPER_PLAN"

with_id() {
    printf '%s\n' "$1" | /usr/bin/sed "s/@ID@/$id/g"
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
    action=$(/usr/bin/sed -n "${step}p" "$plan")

    case "$action" in
        "")
            printf 'fake helper: the plan has no step %s, so unknown\n' "$step" >&2
            with_id '{"id":"@ID@","ok":false,"error":"unknown"}'
            ;;
        "delay "*)
            rest=${action#delay }
            /bin/sleep "${rest%% *}"
            with_id "${rest#* }"
            ;;
        "split "*)
            response=$(with_id "${action#split }")
            printf '%s' "$(printf '%s\n' "$response" | /usr/bin/cut -c1-10)"
            /bin/sleep 0.5
            printf '%s\n' "$(printf '%s\n' "$response" | /usr/bin/cut -c11-)"
            ;;
        hang)
            exec /bin/sleep 30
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
        *)
            with_id "$action"
            ;;
    esac
done

# The helper closes its browser once its stdin ends.
/bin/sleep 0.5
