#!/bin/sh
#
# ============================================================================ #
#                                                                              #
#   /$$      /$$                     /$$    /$$ /$$        /$$$$$$  /$$   /$$  #
#  | $$$    /$$$                    | $$   | $$| $$       /$$__  $$| $$$ | $$  #
#  | $$$$  /$$$$  /$$$$$$   /$$$$$$ | $$   | $$| $$      | $$  \ $$| $$$$| $$  #
#  | $$ $$/$$ $$ /$$__  $$ /$$__  $$|  $$ / $$/| $$      | $$$$$$$$| $$ $$ $$  #
#  | $$  $$$| $$| $$$$$$$$| $$  \__/ \  $$ $$/ | $$      | $$__  $$| $$  $$$$  #
#  | $$\  $ | $$| $$_____/| $$        \  $$$/  | $$      | $$  | $$| $$\  $$$  #
#  | $$ \/  | $$|  $$$$$$$| $$         \  $/   | $$$$$$$$| $$  | $$| $$ \  $$  #
#  |__/     |__/ \_______/|__/          \_/    |________/|__/  |__/|__/  \__/  #
#                                                                              #
# ============================================================================ #
#                - File: lib_json.sh || version="0.61"                         #
# ============================================================================ #
# - Purpose:    Provide shared JSON helpers for MerVLAN settings files.        #
#               Keep unrelated settings and structure intact.                 #
# ============================================================================ #

[ -n "${LIB_JSON_LOADED:-}" ] && return 0 2>/dev/null

: "${MERV_BASE:=/jffs/addons/mervlan}"
: "${SETTINGSDIR:=$MERV_BASE/settings}"
[ -n "${SETTINGS_FILE:-}" ] || SETTINGS_FILE="$MERV_BASE/settings/settings.json"

ensure_json_store() {
    # ensure_json_store [file] [defaults]
    _json_update_store "${1:-$SETTINGS_FILE}" "${2:-}" seed "" "" "" "" || return 1
}

json_escape_string() {
    # json_escape_string <value>
    # Emit the input with JSON string-appropriate escaping for quotes and backslashes.
    # Caller captures stdout; no trailing newline is emitted.
    local value="$1"
    printf '%s' "$value" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\n'
}

json_set_flag() {
    # json_set_flag <key> <value> [file] [defaults]
    [ -n "$1" ] && _json_update_store "${3:-$SETTINGS_FILE}" "${4:-}" scalar "" "" "$1" "$2" || return 1
}

json_get_flag() {
    # json_get_flag <key> [default] [file]
    local key="$1"
    local default_value="${2:-}"
    local file="${3:-$SETTINGS_FILE}"

    [ -n "$key" ] || { printf '%s\n' "$default_value"; return 1; }

    if [ ! -s "$file" ]; then
        printf '%s\n' "$default_value"
        return 0
    fi

    # Extract "VALUE" from a line like:  "KEY": "VALUE",
    # - ignores leading spaces
    # - allows spaces around colon
    # - ignores trailing comma and spaces
    local value
    value="$(sed -n "s/^[[:space:]]*\"$key\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\"[[:space:]]*,\{0,1\}[[:space:]]*$/\\1/p" "$file")"

    if [ -n "$value" ]; then
        printf '%s\n' "$value"
    else
        printf '%s\n' "$default_value"
    fi
}



json_get_int() {
    # json_get_int <key> <default> [file]
    # Returns: sanitized integer or <default> if missing/invalid.
    local key="$1"
    local default_value="$2"
    local file="${3:-$SETTINGS_FILE}"
    local raw num

    # Reuse json_get_flag to extract the raw string
    raw="$(json_get_flag "$key" "$default_value" "$file")"

    # Strip whitespace and quotes (handles "1", " 1 ", etc.)
    num="$(printf '%s' "$raw" | tr -d ' \t\r\n\v\f"')"

    case "$num" in
        ''|*[!0-9]*)
            printf '%s\n' "$default_value"
            return 1
            ;;
        *)
            printf '%s\n' "$num"
            return 0
            ;;
    esac
}


json_ensure_flag() {
    # json_ensure_flag <key> <default> [file]
    local key="$1"
    local default_value="$2"
    local file="${3:-$SETTINGS_FILE}"

    if [ "$(json_get_flag "$key" "__MISSING__" "$file")" != "__MISSING__" ]; then
        return 0
    fi

    json_set_flag "$key" "$default_value" "$file"
}

_json_batch_init_chars() {
    [ -n "${_JB_CHARS_READY:-}" ] && return 0
    _JB_NL='
'
    _JB_TAB=$(printf '\t')
    _JB_CR=$(printf '\r')
    _JB_BS=$(printf '\b')
    _JB_FF=$(printf '\f')
    _JB_CHARS_READY=1
}

_json_batch_replace() {
    _jbr_in="$1"
    _jbr_ch="$2"
    _jbr_rep="$3"
    case "$_jbr_in" in *"$_jbr_ch"*) ;; *) _jbe_out="$_jbr_in"; return 0 ;; esac
    _jbr_res=""
    while :; do
        case "$_jbr_in" in
            *"$_jbr_ch"*)
                _jbr_res="${_jbr_res}${_jbr_in%%"$_jbr_ch"*}${_jbr_rep}"
                _jbr_in="${_jbr_in#*"$_jbr_ch"}"
                ;;
            *)
                _jbe_out="${_jbr_res}${_jbr_in}"
                return 0
                ;;
        esac
    done
}

_json_batch_escape() {
    # Sets _jbe_out to $1 with \, \t, \n, \r, \b, \f backslash-escaped (no forks).
    _jbe_out="$1"
    case "$_jbe_out" in
        *\\*|*"$_JB_TAB"*|*"$_JB_NL"*|*"$_JB_CR"*|*"$_JB_BS"*|*"$_JB_FF"*) ;;
        *) return 0 ;;
    esac
    case "$_jbe_out" in
        *\\*)
            _jbr_in="$_jbe_out"
            _jbr_res=""
            while :; do
                case "$_jbr_in" in
                    *\\*)
                        _jbr_res="${_jbr_res}${_jbr_in%%\\*}\\\\"
                        _jbr_in="${_jbr_in#*\\}"
                        ;;
                    *) _jbe_out="${_jbr_res}${_jbr_in}"; break ;;
                esac
            done
            ;;
    esac
    _json_batch_replace "$_jbe_out" "$_JB_TAB" '\t'
    _json_batch_replace "$_jbe_out" "$_JB_NL" '\n'
    _json_batch_replace "$_jbe_out" "$_JB_CR" '\r'
    _json_batch_replace "$_jbe_out" "$_JB_BS" '\b'
    _json_batch_replace "$_jbe_out" "$_JB_FF" '\f'
}

json_batch_append() {
    # json_batch_append <batch_file> <op> <section> <subsection> <key> <value>
    # Append one escaped 5-field tab-delimited operation for json_apply_batch.
    # Supported ops: scalar, array, existing.
    [ "$#" -eq 6 ] || return 1
    local batch_file="$1" op="$2" sec="$3" sub="$4" key="$5" val="$6"
    local e_sec e_sub e_key e_val

    [ -n "$batch_file" ] || return 1
    case "$op" in scalar|array|existing) ;; *) return 1 ;; esac
    [ -n "$sec" ] || [ -z "$sub" ] || return 1
    [ -n "$key" ] || return 1

    _json_batch_init_chars
    _json_batch_escape "$sec"; e_sec="$_jbe_out"
    _json_batch_escape "$sub"; e_sub="$_jbe_out"
    _json_batch_escape "$key"; e_key="$_jbe_out"
    _json_batch_escape "$val"; e_val="$_jbe_out"

    printf '%s\t%s\t%s\t%s\t%s\n' "$op" "$e_sec" "$e_sub" "$e_key" "$e_val" >> "$batch_file"
}

json_apply_batch() {
    # json_apply_batch <batch_file> [json_file] [defaults]
    # Apply ordered operations from <batch_file> in a single parse and single
    # atomic publication. Fails atomically on any invalid edit or malformed input.
    # An empty batch seeds a missing/empty target from defaults (or {}); an
    # existing-only first operation refuses a missing/empty target, while an
    # existing operation after an initializing op operates on the staged document.
    local batch_file="${1:-}"
    local file="${2:-$SETTINGS_FILE}"
    local defaults="${3:-}"

    [ -n "$batch_file" ] && [ -f "$batch_file" ] && [ -r "$batch_file" ] || return 1
    _json_update_store "$file" "$defaults" batch "" "" "$batch_file" "" || return 1
}

json_apply_kv_file() {
    # json_apply_kv_file <kv_file> [json_file] [defaults]
    # Merge key\tvalue lines into the target JSON file in a single parse and
    # atomic publication without disturbing other keys. Fails atomically on
    # invalid edits or malformed input.
    local kv_file="${1:-}"
    local file="${2:-$SETTINGS_FILE}"
    local defaults="${3:-}"

    [ -n "$kv_file" ] || return 0
    [ -f "$kv_file" ] || return 0

    _json_update_store "$file" "$defaults" kv "" "" "$kv_file" "" || return 1
}

json_escape_key() {
    # json_escape_key <key>
    # Escape special regex characters in a JSON key so it can be used safely
    # inside sed/awk patterns.
    printf '%s' "$1" | sed 's/[][\\.^$*]/\\&/g'
}


json_get_scalar() {
    # json_get_scalar <key> <file>
    # Read a scalar value for "KEY" from a JSON file. Handles quoted
    # strings and bare numeric/boolean tokens and trims whitespace.
    local key="$1" file="$2" key_re
    [ -n "$key" ] || return 1
    [ -f "$file" ] || return 1

    key_re=$(json_escape_key "$key")

    # 1) Try quoted string
    sed -n "s/.*\"$key_re\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$file" | head -1 | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' && return 0

    # 2) Fallback to unquoted token (numbers, true, false, null)
    sed -n "s/.*\"$key_re\"[[:space:]]*:[[:space:]]*\([^,}[:space:]]*\).*/\1/p" "$file" | head -1 | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}


json_get_section_value() {
    # json_get_section_value <section> <key> <file>
    # Extract string value from a nested JSON object: "Section": { "KEY": "VALUE" }
    local section="$1" key="$2" file="$3"
    [ -n "$section" ] || return 1
    [ -n "$key" ] || return 1
    [ -f "$file" ] || return 1

    awk -v sec="$section" -v key="$key" '
        BEGIN { in_section=0; depth=0 }
        {
            line = $0
            if (!in_section) {
                if (line ~ ("\""sec"\"[[:space:]]*:[[:space:]]*\\{")) {
                    in_section=1
                    t = line; gsub(/[^{}]/, "", t)
                    depth += gsub(/\{/, "&", t) - gsub(/\}/, "&", t)
                }
            } else {
                # Update depth using temp variable (preserve original line)
                t = line; gsub(/[^{}]/, "", t)
                depth += gsub(/\{/, "&", t) - gsub(/\}/, "&", t)

                # Match the key and extract value using dynamic pattern
                key_pattern = "\"" key "\"[[:space:]]*:[[:space:]]*\""
                if (line ~ key_pattern) {
                    # Build dynamic sub patterns (variables not interpolated in /regex/)
                    sub_pattern = ".*\"" key "\"[[:space:]]*:[[:space:]]*\""
                    sub(sub_pattern, "", line)
                    sub(/".*/, "", line)
                    print line
                    exit
                }
                if (depth <= 0) exit
            }
        }
    ' "$file" | head -1
}


json_set_section_value() {
    # json_set_section_value <section> <key> <value> [file]
    [ -n "$1" ] && [ -n "$2" ] &&
        _json_update_store "${4:-$SETTINGS_FILE}" "" scalar "$1" "" "$2" "$3" || return 1
}

json_get_section_int() {
    # json_get_section_int <section> <key> <file>
    # Returns digits-only numeric extraction from a nested section value.
    local val
    val=$(json_get_section_value "$1" "$2" "$3") || return 1
    echo "$val" | grep -o '^[0-9]\+' || :
}


json_get_section2_value() {
    # json_get_section2_value <section1> <section2> <key> <file>
    # Extract string value from a 2-level nested object: "Section1": { "Section2": { "KEY": "VALUE" } }
    local section1="$1" section2="$2" key="$3" file="$4"
    [ -n "$section1" ] || return 1
    [ -n "$section2" ] || return 1
    [ -n "$key" ] || return 1
    [ -f "$file" ] || return 1

    awk -v sec1="$section1" -v sec2="$section2" -v key="$key" '
        BEGIN { in1=0; in2=0; depth1=0; depth2=0 }
        {
            line=$0
            if (!in1) {
                if (line ~ ("\""sec1"\"[[:space:]]*:[[:space:]]*{")) {
                    in1=1
                    tmp=line
                    gsub(/[^{}]/, "", tmp)
                    depth1 += gsub(/\{/, "&", tmp) - gsub(/\}/, "&", tmp)
                }
                next
            }

            if (in1 && !in2) {
                tmp=line
                gsub(/[^{}]/, "", tmp)
                depth1 += gsub(/\{/, "&", tmp) - gsub(/\}/, "&", tmp)

                if (line ~ ("\""sec2"\"[[:space:]]*:[[:space:]]*{")) {
                    in2=1
                    tmp2=line
                    gsub(/[^{}]/, "", tmp2)
                    depth2 += gsub(/\{/, "&", tmp2) - gsub(/\}/, "&", tmp2)
                }

                if (depth1 <= 0) exit
                next
            }

            if (in2) {
                tmp=line
                gsub(/[^{}]/, "", tmp)
                depth2 += gsub(/\{/, "&", tmp) - gsub(/\}/, "&", tmp)

                if (line ~ ("\""key"\"[[:space:]]*:[[:space:]]*\"")) {
                    # BusyBox awk implements the POSIX two-argument match()
                    # form but not the gawk third capture-array argument. Keep
                    # the match portable, then strip the JSON key/punctuation
                    # from the matched token using POSIX substr()/sub().
                    if (match(line, "\""key"\"[[:space:]]*:[[:space:]]*\"[^\"]*\"")) {
                        value=substr(line, RSTART, RLENGTH)
                        sub(/^[^:]*:[[:space:]]*"/, "", value)
                        sub(/"[[:space:]]*$/, "", value)
                        print value
                        exit
                    }
                }

                if (depth2 <= 0) exit
            }
        }
    ' "$file" | head -1
}


json_set_section2_value() {
    # json_set_section2_value <section1> <section2> <key> <value> [file]
    [ -n "$1" ] && [ -n "$2" ] && [ -n "$3" ] &&
        _json_update_store "${5:-$SETTINGS_FILE}" "" scalar "$1" "$2" "$3" "$4" || return 1
}

json_get_section2_int() {
    # json_get_section2_int <section1> <section2> <key> <file>
    # Returns digits-only numeric extraction from a 2-level nested section value.
    local val
    val=$(json_get_section2_value "$1" "$2" "$3" "$4") || return 1
    echo "$val" | grep -o '^[0-9]\+' || :
}


json_get_array() {
    # json_get_array <key> <file>
    # Extract a top-level JSON array and return elements as space-separated list
    local key="$1" file="$2"
    [ -n "$key" ] || return 1
    [ -f "$file" ] || return 1

    awk -v key="$key" '
        BEGIN { in_section=0; content="" }
        {
            if (!in_section) {
                # Look for the key and then ensure the line actually contains an array start
                if ($0 ~ ("\""key"\"[[:space:]]*:[[:space:]]*")) {
                    if (index($0, "[") == 0) {
                        next
                    }
                    in_section=1
                    sub(/.*\[/, "")
                    content = $0
                    if (index(content, "]") > 0) {
                        sub(/\].*/, "", content)
                        print content
                        exit
                    }
                    next
                }
            } else {
                if (index($0, "]") > 0) {
                    sub(/\].*/, "", $0)
                    content = content " " $0
                    print content
                    exit
                }
                content = content " " $0
            }
        }
    ' "$file" | head -1 | sed 's/[[:space:]]//g; s/"//g; s/,/ /g'
}


json_get_section_array() {
    # json_get_section_array <section> <key> <file>
    # Extract a nested array Section.KEY as space-separated list (quotes removed)
    local section="$1" key="$2" file="$3"
    [ -n "$section" ] || return 1
    [ -n "$key" ] || return 1
    [ -f "$file" ] || return 1

    awk -v sec="$section" -v key="$key" '
        BEGIN { in_section=0; depth=0 }
        {
            if (!in_section) {
                # Look for the section start and begin tracking brace depth
                if ($0 ~ ("\""sec"\"[[:space:]]*:[[:space:]]*{")) {
                    in_section=1
                    tmp=$0
                    gsub(/[^{}]/, "", tmp)
                    depth += gsub(/\{/, "&", tmp) - gsub(/\}/, "&", tmp)
                }
            } else {
                line=$0
                # Use tmp copy for brace 
                tmp=line
                gsub(/[^{}]/, "", tmp)
                depth += gsub(/\{/, "&", tmp) - gsub(/\}/, "&", tmp)

                # Search the original line for the key and then ensure the array start is present
                if (line ~ ("\""key"\"[[:space:]]*:[[:space:]]*")) {
                    if (index(line, "[") == 0) {
                        if (depth <= 0) exit
                        next
                    }

                    sub(/.*\[/, "", line)
                    content = line
                    if (index(content, "]") > 0) {
                        sub(/\].*/, "", content)
                        print content
                        exit
                    }
                    # Continue reading subsequent lines until the closing bracket
                    while (getline) {
                        line=$0
                        if (index(line, "]") > 0) {
                            sub(/\].*/, "", line)
                            content = content " " line
                            print content
                            exit
                        }
                        content = content " " line
                    }
                }

                if (depth <= 0) exit
            }
        }
    ' "$file" | head -1 | sed 's/[[:space:]]//g; s/"//g; s/,/ /g'
}

json_set_array() {
    # json_set_array <key> <space-separated-values> [file] [defaults]
    [ -n "$1" ] && _json_update_store "${3:-$SETTINGS_FILE}" "${4:-}" array "" "" "$1" "$2" || return 1
}


# ============================================================================ #
#                      HARDWARE SECTION EXTRACTION                             #
# Extract and inject the Hardware section for node sync (preserve node HW)     #
# ============================================================================ #

# json_extract_hardware_section — Extract the entire "Hardware": {...} block
# Args: $1=json_file
# Outputs: The Hardware section JSON block (including "Hardware": { ... })
# Returns: 0 on success, 1 if not found
json_extract_hardware_section() {
    _jeh_file="$1"
    [ -f "$_jeh_file" ] || return 1

    awk '
        BEGIN { in_hw=0; depth=0; hw_depth=0; started=0 }
        {
            line = $0

            # Detect start of Hardware section
            if (!in_hw && line ~ /"Hardware"[[:space:]]*:[[:space:]]*\{/) {
                in_hw = 1
                started = 1
                # Count braces on this line
                t = line; gsub(/[^{}]/, "", t)
                hw_depth = gsub(/\{/, "&", t) - gsub(/\}/, "&", t)
                depth = hw_depth
                print line
                next
            }

            if (in_hw) {
                print line
                # Update depth
                t = line; gsub(/[^{}]/, "", t)
                depth += gsub(/\{/, "&", t) - gsub(/\}/, "&", t)
                # Exit when depth returns to 0
                if (depth <= 0) {
                    exit 0
                }
            }
        }
        END { if (!started) exit 1 }
    ' "$_jeh_file"
}

# json_replace_hardware_section — Replace Hardware section in target with source's
# Args: $1=source_file (with Hardware to keep), $2=target_file (to update)
# Returns: 0 on success, 1 on failure
json_replace_hardware_section() {
    _jrh_src="$1"
    _jrh_tgt="$2"
    _jrh_tmp="${_jrh_tgt}.hw_merge.$$"

    [ -f "$_jrh_src" ] || return 1
    [ -f "$_jrh_tgt" ] || return 1

    # Extract Hardware section from source
    _jrh_hw_block=$(json_extract_hardware_section "$_jrh_src") || return 1
    [ -n "$_jrh_hw_block" ] || return 1

    # Keep the destination delimiter. The source Hardware block may have
    # been the last property, while the destination can have following keys.
    JSON_HARDWARE_BLOCK="$_jrh_hw_block" awk '
        BEGIN {
            hw_block=ENVIRON["JSON_HARDWARE_BLOCK"]
            sub(/,[[:space:]]*$/, "", hw_block)
        }
        {
            line=$0

            if (!in_hw && line ~ /"Hardware"[[:space:]]*:[[:space:]]*\{/) in_hw=1
            if (in_hw) {
                t=line
                gsub(/[^{}]/, "", t)
                depth += gsub(/\{/, "&", t) - gsub(/\}/, "&", t)
                if (depth <= 0) {
                    print hw_block (line ~ /}[[:space:]]*,[[:space:]]*$/ ? "," : "")
                    in_hw=0
                }
                next
            }

            print line
        }
    ' "$_jrh_tgt" > "$_jrh_tmp" || { rm -f "$_jrh_tmp"; return 1; }

    mv "$_jrh_tmp" "$_jrh_tgt" 2>/dev/null || { rm -f "$_jrh_tmp"; return 1; }
    return 0
}

# ============================================================================ #
# json_get_hw_value — Get a value from the Hardware section                    #
# Args: $1=key, $2=default, $3=file (optional, defaults to SETTINGS_FILE)      #
# Outputs: The value if found, otherwise the default                           #
# ============================================================================ #
json_get_hw_value() {
    _jghv_key="$1"
    _jghv_default="${2:-}"
    _jghv_file="${3:-$SETTINGS_FILE}"

    [ -n "$_jghv_key" ] || { printf '%s\n' "$_jghv_default"; return 1; }
    [ -f "$_jghv_file" ] || { printf '%s\n' "$_jghv_default"; return 1; }

    # Extract Hardware section, then parse the key within it
    _jghv_hw_block=$(json_extract_hardware_section "$_jghv_file" 2>/dev/null)
    if [ -z "$_jghv_hw_block" ]; then
        printf '%s\n' "$_jghv_default"
        return 1
    fi

    # Parse the key from within the Hardware block
    _jghv_value=$(printf '%s\n' "$_jghv_hw_block" | \
        sed -n "s/^[[:space:]]*\"$_jghv_key\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\"[[:space:]]*,\\{0,1\\}[[:space:]]*$/\\1/p")

    if [ -n "$_jghv_value" ]; then
        printf '%s\n' "$_jghv_value"
    else
        printf '%s\n' "$_jghv_default"
    fi
}

# json_get_hw_int — Get an integer value from the Hardware section
# Args: $1=key, $2=default, $3=file (optional)
# Outputs: The sanitized integer or default
json_get_hw_int() {
    _jghi_key="$1"
    _jghi_default="$2"
    _jghi_file="${3:-$SETTINGS_FILE}"

    _jghi_raw=$(json_get_hw_value "$_jghi_key" "$_jghi_default" "$_jghi_file")

    # Strip whitespace and quotes
    _jghi_num=$(printf '%s' "$_jghi_raw" | tr -d ' \t\r\n\v\f"')

    case "$_jghi_num" in
        ''|*[!0-9]*)
            printf '%s\n' "$_jghi_default"
            return 1
            ;;
        *)
            printf '%s\n' "$_jghi_num"
            return 0
            ;;
    esac
}

# ============================================================================ #
# json_reset_trunks_section — Reset Trunks to default values for nodes        #
# Args: $1=file to modify                                                      #
# Returns: 0 on success, 1 on failure                                          #
# Purpose: Prevents trunk configurations from being applied on nodes.          #
#          Only the main router should have trunk capability.                  #
# ============================================================================ #
json_reset_trunks_section() {
    _jrt_file="$1"
    _jrt_tmp="${_jrt_file}.trunk_reset.$$"

    [ -f "$_jrt_file" ] || return 1

    # Generate default Trunks section
    _jrt_default_trunks='    "Trunks": {
      "_description": "Per-port trunk enable plus tagged/untagged membership",
      "TRUNK1": "0",
      "TRUNK2": "0",
      "TRUNK3": "0",
      "TRUNK4": "0",
      "TRUNK5": "0",
      "TRUNK6": "0",
      "TRUNK7": "0",
      "TRUNK8": "0",

      "TAGGED_TRUNK1": "none",
      "TAGGED_TRUNK2": "none",
      "TAGGED_TRUNK3": "none",
      "TAGGED_TRUNK4": "none",
      "TAGGED_TRUNK5": "none",
      "TAGGED_TRUNK6": "none",
      "TAGGED_TRUNK7": "none",
      "TAGGED_TRUNK8": "none",

      "UNTAGGED_TRUNK1": "none",
      "UNTAGGED_TRUNK2": "none",
      "UNTAGGED_TRUNK3": "none",
      "UNTAGGED_TRUNK4": "none",
      "UNTAGGED_TRUNK5": "none",
      "UNTAGGED_TRUNK6": "none",
      "UNTAGGED_TRUNK7": "none",
      "UNTAGGED_TRUNK8": "none"
    }'

    # Replace Trunks section in file
    awk -v trunks_block="$_jrt_default_trunks" '
        BEGIN { in_trunks=0; depth=0; printed_trunks=0 }
        {
            line = $0

            # Detect start of Trunks section
            if (!in_trunks && line ~ /"Trunks"[[:space:]]*:[[:space:]]*\{/) {
                in_trunks = 1
                t = line; gsub(/[^{}]/, "", t)
                depth = gsub(/\{/, "&", t) - gsub(/\}/, "&", t)
                # Print the default Trunks block instead
                if (!printed_trunks) {
                    print trunks_block
                    printed_trunks = 1
                }
                next
            }

            if (in_trunks) {
                # Update depth
                t = line; gsub(/[^{}]/, "", t)
                depth += gsub(/\{/, "&", t) - gsub(/\}/, "&", t)
                # Skip lines until we exit Trunks section
                if (depth <= 0) {
                    in_trunks = 0
                }
                next
            }

            # Print all non-Trunks lines
            print line
        }
    ' "$_jrt_file" > "$_jrt_tmp" || { rm -f "$_jrt_tmp"; return 1; }

    mv "$_jrt_tmp" "$_jrt_file" 2>/dev/null || { rm -f "$_jrt_tmp"; return 1; }
    return 0
}

# merv_node_list : Emit "<n> <ip>" lines for every node with a valid configured
# IPv4. Self-contained: inline IPv4 validation + local MERV_MAX_NODES default so
# it works even when var_settings.sh has not been sourced. Reads the structured
# Nodes section first, then falls back to a flat top-level "NODEn" key for
# pre-structured installs. An optional settings-file argument avoids changing
# the read-only SETTINGS_FILE runtime path during staged maintenance checks.
merv_node_list() {
    _mnl_file="${1:-${SETTINGS_FILE:-}}"
    _mnl_max="${MERV_MAX_NODES:-10}"
    _mnl_i=1
    while [ "$_mnl_i" -le "$_mnl_max" ]; do
        _mnl_val=$(json_get_section_value "Nodes" "NODE${_mnl_i}" "$_mnl_file" 2>/dev/null)
        [ -n "$_mnl_val" ] || _mnl_val=$(json_get_flag "NODE${_mnl_i}" "" "$_mnl_file" 2>/dev/null)
        if [ -n "$_mnl_val" ] && [ "$_mnl_val" != "none" ]; then
            case "$_mnl_val" in
                *.*.*.*)
                    if printf '%s\n' "$_mnl_val" | awk -F. 'NF==4 { for (i=1;i<=4;i++) if ($i !~ /^[0-9]+$/ || $i<0 || $i>255) exit 1; exit 0 } { exit 1 }'; then
                        printf '%s %s\n' "$_mnl_i" "$_mnl_val"
                    fi
                    ;;
            esac
        fi
        _mnl_i=$((_mnl_i + 1))
    done
}

# Resolve the effective access-VLAN policy for one logical Ethernet port.
# Nodes are intentionally strict: an absent node override is known-native
# (none), never an implicit fallback to the MAIN router's port policy.
# Output is one normalized value: none, trunk, or numeric 2..4094.
merv_effective_eth_vlan() {
    _meev_index="$1"
    _meev_file="${2:-${SETTINGS_FILE:-}}"
    _meev_node="${3:-${NODE_ID:-none}}"
    _meev_key=""
    _meev_value=""
    _meev_lower=""

    case "$_meev_index" in ''|*[!0-9]*|0) return 1 ;; esac
    case "$_meev_node" in
        ''|none|NONE|main|MAIN)
            _meev_key="ETH${_meev_index}_VLAN"
            _meev_value="$(json_get_section2_value "VLAN" "Ethernet_ports" "$_meev_key" "$_meev_file" 2>/dev/null)"
            [ -n "$_meev_value" ] || _meev_value="$(json_get_scalar "$_meev_key" "$_meev_file" 2>/dev/null)"
            ;;
        1|2|3|4|5|6|7|8|9|10)
            _meev_key="NODE${_meev_node}_ETH${_meev_index}_VLAN"
            # json_get_scalar deliberately supports the current nested
            # Node_overrides shape and the old flat compatibility shape.
            _meev_value="$(json_get_scalar "$_meev_key" "$_meev_file" 2>/dev/null)"
            ;;
        *) return 1 ;;
    esac

    _meev_value="$(printf '%s' "$_meev_value" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    _meev_lower="$(printf '%s' "$_meev_value" | tr 'A-Z' 'a-z')"
    case "$_meev_lower" in
        ''|none|asus) printf '%s\n' none; return 0 ;;
        trunk) printf '%s\n' trunk; return 0 ;;
    esac

    case "$_meev_value" in *[!0-9]*) return 1 ;; esac
    if [ "$_meev_value" -ge 2 ] 2>/dev/null && [ "$_meev_value" -le 4094 ] 2>/dev/null; then
        printf '%s\n' "$_meev_value"
        return 0
    fi
    return 1
}

# Node role is persisted explicitly so a configured legacy node never changes
# its WAN transport merely because it is upgraded.  Missing is therefore the
# compatibility value `standalone`; only the UI's new-node draft uses AiMesh.
merv_node_role() {
    _mnr_slot="$1"
    _mnr_file="${2:-${SETTINGS_FILE:-}}"
    case "$_mnr_slot" in 1|2|3|4|5|6|7|8|9|10) ;; *) return 1 ;; esac
    _mnr_value=$(json_get_section_value "Nodes" "NODE${_mnr_slot}_ROLE" "$_mnr_file" 2>/dev/null)
    [ -n "$_mnr_value" ] || _mnr_value=$(json_get_scalar "NODE${_mnr_slot}_ROLE" "$_mnr_file" 2>/dev/null)
    _mnr_value=$(printf '%s' "$_mnr_value" | tr 'A-Z' 'a-z' | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    case "$_mnr_value" in
        '') printf '%s\n' standalone; return 0 ;;
        aimesh|standalone) printf '%s\n' "$_mnr_value"; return 0 ;;
        *) return 1 ;;
    esac
}

# Read a configured WAN Native mode without applying any topology policy.
# Numeric values are normalized while ASUS/default aliases are always `none`.
merv_configured_wan_native_value() {
    _mcnv_target="${1:-none}"
    _mcnv_file="${2:-${SETTINGS_FILE:-}}"
    case "$_mcnv_target" in
        none|0|MAIN|main|'') _mcnv_key=WAN_NATIVE_MAIN ;;
        1|2|3|4|5|6|7|8|9|10) _mcnv_key="WAN_NATIVE_NODE${_mcnv_target}" ;;
        *) return 1 ;;
    esac
    _mcnv_value=$(json_get_section2_value "VLAN" "WAN_Native" "$_mcnv_key" "$_mcnv_file" 2>/dev/null)
    [ -n "$_mcnv_value" ] || _mcnv_value=$(json_get_scalar "$_mcnv_key" "$_mcnv_file" 2>/dev/null)
    _mcnv_value=$(printf '%s' "$_mcnv_value" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    case "$(printf '%s' "$_mcnv_value" | tr 'A-Z' 'a-z')" in
        ''|none|asus) printf '%s\n' none; return 0 ;;
    esac
    case "$_mcnv_value" in *[!0-9]*) return 1 ;; esac
    [ "$_mcnv_value" -ge 2 ] 2>/dev/null && [ "$_mcnv_value" -le 4094 ] 2>/dev/null || return 1
    printf '%s\n' "$_mcnv_value"
}

# Effective node WAN Native policy.  AiMesh inherits MAIN at runtime while
# retaining its own configured value untouched for a future Standalone switch.
merv_effective_wan_native_value() {
    _mewnv_target="${1:-none}"
    _mewnv_file="${2:-${SETTINGS_FILE:-}}"
    case "$_mewnv_target" in
        none|0|MAIN|main|'') merv_configured_wan_native_value none "$_mewnv_file"; return $? ;;
        1|2|3|4|5|6|7|8|9|10) ;;
        *) return 1 ;;
    esac
    _mewnv_role=$(merv_node_role "$_mewnv_target" "$_mewnv_file") || return 1
    case "$_mewnv_role" in
        aimesh) merv_configured_wan_native_value none "$_mewnv_file" ;;
        standalone) merv_configured_wan_native_value "$_mewnv_target" "$_mewnv_file" ;;
        *) return 1 ;;
    esac
}

# Return a stable, labelled digest for the canonical configured-node list.
# BusyBox builds vary: some omit cksum while retaining md5sum or OpenSSL, so
# callers must not make a security decision depend on one optional applet.
merv_node_list_digest() {
    _mnld_nodes=$(merv_node_list 2>/dev/null) || return 1
    # The observation/trust grant is reusable only while every setting that
    # selects a management endpoint remains identical.  Keep the canonical
    # ASUS identity, role, effective mode, native candidate, trust identity
    # input, and SSH port together in the digest rather than keying it only to
    # the visible NODE<n> address.
    _mnld_nodes=$(while IFS=' ' read -r _mnld_slot _mnld_ip _mnld_extra || [ -n "$_mnld_slot" ]; do
        [ -n "$_mnld_slot" ] || continue
        [ -z "$_mnld_extra" ] || exit 1
        _mnld_role=$(merv_node_role "$_mnld_slot" "${SETTINGS_FILE:-}" 2>/dev/null) || exit 1
        _mnld_mode=$(merv_effective_wan_native_value "$_mnld_slot" "${SETTINGS_FILE:-}" 2>/dev/null) || exit 1
        _mnld_native=$(json_get_section_value "Nodes" "NODE${_mnld_slot}_WAN_NATIVE_IP" "${SETTINGS_FILE:-}" 2>/dev/null)
        [ -n "$_mnld_native" ] || _mnld_native=$(json_get_scalar "NODE${_mnld_slot}_WAN_NATIVE_IP" "${SETTINGS_FILE:-}" 2>/dev/null)
        _mnld_mac=$(json_get_scalar "AUTO_NODE${_mnld_slot}_MAC" "${SETTINGS_FILE:-}" 2>/dev/null)
        _mnld_port=$(json_get_section_value "General" "NODE_SSH_PORT" "${SETTINGS_FILE:-}" 2>/dev/null)
        [ -n "$_mnld_port" ] || _mnld_port=$(json_get_scalar "NODE_SSH_PORT" "${SETTINGS_FILE:-}" 2>/dev/null)
        [ -n "$_mnld_port" ] || _mnld_port=22
        printf '%s %s role=%s effective=%s native=%s mac=%s port=%s\n' \
            "$_mnld_slot" "$_mnld_ip" "$_mnld_role" "$_mnld_mode" \
            "${_mnld_native:-none}" "${_mnld_mac:-none}" "$_mnld_port"
    done <<EOF
$_mnld_nodes
EOF
    ) || return 1

    if type cksum >/dev/null 2>&1; then
        _mnld_digest=$(printf '%s\n' "$_mnld_nodes" | cksum 2>/dev/null | awk '{print $1 "." $2}')
        case "$_mnld_digest" in
            [0-9]*.[0-9]*) printf 'cksum:%s\n' "$_mnld_digest"; return 0 ;;
        esac
    fi
    if type md5sum >/dev/null 2>&1; then
        _mnld_digest=$(printf '%s\n' "$_mnld_nodes" | md5sum 2>/dev/null | awk '{print $1}')
        case "$_mnld_digest" in
            [0-9A-Fa-f][0-9A-Fa-f]*) printf 'md5:%s\n' "$_mnld_digest"; return 0 ;;
        esac
    fi
    if type openssl >/dev/null 2>&1; then
        _mnld_digest=$(printf '%s\n' "$_mnld_nodes" | openssl dgst -md5 2>/dev/null | awk '{print $NF}')
        case "$_mnld_digest" in
            [0-9A-Fa-f][0-9A-Fa-f]*) printf 'md5:%s\n' "$_mnld_digest"; return 0 ;;
        esac
    fi
    return 1
}

# Produce a stable digest of the persisted settings that can affect nodes.
# The local-only keys are removed line-by-line before hashing. This is a
# change-detection aid, not a security digest; prefer md5sum when available and
# fall back to cksum on minimal BusyBox builds.
merv_settings_node_sync_digest() {
    _msnsd_file="${1:-${SETTINGS_FILE:-}}"
    [ -f "$_msnsd_file" ] || return 1

    if type md5sum >/dev/null 2>&1; then
        _msnsd_hash=$(awk '
            $0 !~ /"AUTO_SYNC_SETTINGS"[[:space:]]*:/ &&
            $0 !~ /"HTML_CLIENT_REFRESH_MINUTES"[[:space:]]*:/ &&
            $0 !~ /"EXPERIMENTAL"[[:space:]]*:/ &&
            $0 !~ /"NODE_PARALLELISM"[[:space:]]*:/ { print }
        ' "$_msnsd_file" | md5sum 2>/dev/null | awk '{print $1}')
        case "$_msnsd_hash" in
            [0-9A-Fa-f][0-9A-Fa-f]*) printf 'md5:%s\n' "$_msnsd_hash"; return 0 ;;
        esac
    fi

    if type cksum >/dev/null 2>&1; then
        _msnsd_hash=$(awk '
            $0 !~ /"AUTO_SYNC_SETTINGS"[[:space:]]*:/ &&
            $0 !~ /"HTML_CLIENT_REFRESH_MINUTES"[[:space:]]*:/ &&
            $0 !~ /"EXPERIMENTAL"[[:space:]]*:/ &&
            $0 !~ /"NODE_PARALLELISM"[[:space:]]*:/ { print }
        ' "$_msnsd_file" | cksum 2>/dev/null | awk '{print $1 ":" $2}')
        case "$_msnsd_hash" in
            [0-9]*:[0-9]*) printf 'cksum:%s\n' "$_msnsd_hash"; return 0 ;;
        esac
    fi

    return 1
}

# ============================================================================
# Explicit JSON contracts
# ============================================================================
# The legacy helpers predate concurrent action handling and often use a
# default-value/zero-output convention.  Security-sensitive callers use these
# wrappers instead: getters distinguish missing data from an empty value and
# setters render to a private sibling before a single rename commits the file.

_json_contract_key_valid() {
    case "${1:-}" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
}

_json_contract_value_valid() {
    [ "${#1}" -le 4096 ] 2>/dev/null || return 1
    case "$1" in *'
'*) return 1 ;; esac
    printf '%s' "${1:-}" | LC_ALL=C grep -q '[[:cntrl:]]' 2>/dev/null && return 1
    return 0
}

_json_contract_path_valid() {
    case "$1" in ''|*..*|*[!A-Za-z0-9_./-]*) return 2 ;; esac
}

_json_update_store() (
    local file="$1" defaults="$2" edit="$3" dir source candidate work attempt rc target_empty
    local metadata mode owner group actual actual_mode actual_owner actual_group ignored
    local perms bits special digit bit cleanup_quoted cleanup_rest
    shift 3

    case "$file" in /*|./*|../*) ;; *) file="./$file" ;; esac
    # Decline both live and dangling leaf symlinks before reading or writing.
    [ ! -L "$file" ] || return 3
    source=""
    target_empty=0
    if [ -f "$file" ]; then
        if [ -s "$file" ]; then
            [ "$edit" != seed ] || return 0
            source="$file"
        elif [ "$edit" = existing ]; then
            return 2
        else
            target_empty=1
        fi
    elif [ "$edit" = existing ]; then
        return 1
    elif [ -e "$file" ]; then
        return 3
    fi

    # The parser checks the entire input, then renders only a validated edit.
    # Require the final marker so a partial render cannot be published.
    rc=0
    candidate=$(JSON_STORE_TARGET_EMPTY="$target_empty" _json_store_parse "$source" "$edit" "$defaults" "$@") || rc=$?
    case "$rc" in
        0) ;;
        2) [ -n "$source" ] && return 2; return 3 ;;
        4) return 0 ;;
        5) return 2 ;;
        *) return "$rc" ;;
    esac
    case "$candidate" in
        *'
MERV_JSON_COMPLETE') candidate=${candidate%'
MERV_JSON_COMPLETE'} ;;
        *) return 3 ;;
    esac

    dir=${file%/*}
    [ -d "${dir:-/}" ] || mkdir -p "$dir" 2>/dev/null || return 3
    # Use bounded exclusive creation. Subshells can have the same PID.
    attempt=0
    while :; do
        work="$dir/.json.$$.$attempt"
        if (umask 077; mkdir "$work") 2>/dev/null; then break; fi
        attempt=$((attempt + 1))
        [ "$attempt" -lt 10 ] || return 3
    done
    # Bind the single-quoted literal path at registration time: BusyBox ash
    # 1.25.1 unwinds inherited and function-local scopes before subshell EXIT.
    cleanup_quoted="'"
    cleanup_rest="$work"
    while :; do
        case "$cleanup_rest" in
            *\'*)
                cleanup_quoted="${cleanup_quoted}${cleanup_rest%%\'*}'\\''"
                cleanup_rest="${cleanup_rest#*\'}"
                ;;
            *)
                cleanup_quoted="${cleanup_quoted}${cleanup_rest}'"
                break
                ;;
        esac
    done
    trap "rm -rf -- $cleanup_quoted" 0
    trap 'exit 3' HUP INT TERM
    printf '%s' "$candidate" > "$work/candidate" || return 3

    if [ -f "$file" ]; then
        # Read numeric ownership and mode with the existing portable ls form.
        # Apply metadata in this private directory before the single rename.
        metadata=$(LC_ALL=C ls -lnd "$file") || return 3
        IFS=' ' read -r mode ignored owner group ignored <<EOF_META
$metadata
EOF_META
        case "$mode" in -?????????) ;; *) return 3 ;; esac
        case "$owner:$group" in :*|*:|*[!0-9:]*) return 3 ;; esac
        actual=$(LC_ALL=C ls -lnd "$work/candidate") || return 3
        IFS=' ' read -r actual_mode ignored actual_owner actual_group ignored <<EOF_META
$actual
EOF_META
        if [ "$actual_mode $actual_owner $actual_group" != "$mode $owner $group" ]; then
            if [ "$actual_owner $actual_group" != "$owner $group" ]; then
                chown "$owner:$group" "$work/candidate" || return 3
            fi
            bits=${mode#-}
            perms=
            special=0
            for bit in 4 2 1; do
                digit=0
                case "$bits" in r*) digit=4 ;; esac
                case "$bits" in ?w*) digit=$((digit + 2)) ;; esac
                case "$bits" in ??[xst]*) digit=$((digit + 1)) ;; esac
                case "$bits" in ??[sStT]*) special=$((special + bit)) ;; esac
                perms="$perms$digit"
                bits=${bits#???}
            done
            chmod "$special$perms" "$work/candidate" || return 3
            actual=$(LC_ALL=C ls -lnd "$work/candidate") || return 3
            IFS=' ' read -r actual_mode ignored actual_owner actual_group ignored <<EOF_META
$actual
EOF_META
            [ "$actual_mode $actual_owner $actual_group" = "$mode $owner $group" ] || return 3
        fi
    fi
    [ ! -L "$file" ] && [ ! -d "$file" ] && mv -f "$work/candidate" "$file" || return 3
)

_json_contract_validate_file() {
    [ -f "$1" ] && [ -s "$1" ] || return 1
    _json_store_parse "$1" "" "" "" "" "" "" >/dev/null 2>&1 || return 1
}

_json_store_parse() {
    # BusyBox awk can split records at NUL bytes. Map those bytes to invalid
    # JSON and append a distinct EOF marker only after a successful full read.
    {
        if [ -n "$1" ]; then
            tr '\000\002' '\001\001' < "$1" && printf '\002\n' || exit 1
        fi
        if [ "$2" = kv ] || [ "$2" = batch ]; then
            tr '\000\002' '\001\001' < "$6" && printf '\002\n' || exit 1
        fi
    } | JSON_STORE_SOURCE="$1" JSON_STORE_EDIT="$2" JSON_STORE_DEFAULTS="$3" \
    JSON_STORE_SECTION="$4" JSON_STORE_SUBSECTION="$5" JSON_STORE_KEY="$6" \
    JSON_STORE_VALUE="$7" JSON_STORE_TARGET_EMPTY="${JSON_STORE_TARGET_EMPTY:-0}" LC_ALL=C awk '
        function add(t, v, start, stop) {
            tok[++nt]=t
            val[nt]=v
            if (edit!="") { first[nt]=start; last[nt]=stop }
        }
        function parse_value( t, start, ok ) {
            start=pos
            t=tok[pos]
            if (t=="{") ok=parse_object(start)
            else if (t=="[") ok=parse_array()
            else if (t=="S" || (t=="W" && (val[pos] ~ /^(true|false|null)$/ ||
                     val[pos] ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$/))) {
                pos++
                ok=1
            }
            if (edit!="") end[start]=pos-1
            return ok
        }
        function parse_object(obj,    k, v, kn, c) {
            pos++
            if (tok[pos]=="}") { pos++; return 1 }
            while (1) {
                if (tok[pos]!="S" || tok[pos+1]!=":") return 0
                k=pos
                pos+=2
                v=pos
                if (!parse_value()) return 0
                if (do_index) {
                    kn=(index(val[k],"\\") ? key_name(val[k]) : val[k])
                    if ((obj,kn) in obj_mem) obj_mem[obj,kn]=-1
                    else obj_mem[obj,kn]=v
                    if (obj!=1) {
                        c=++flat_cnt[kn]
                        flat_tok[kn,c]=v
                    }
                }
                if (tok[pos]=="}") { pos++; return 1 }
                if (tok[pos++]!=",") return 0
            }
        }
        function parse_array() {
            pos++
            if (tok[pos]=="]") { pos++; return 1 }
            while (1) {
                if (!parse_value()) return 0
                if (tok[pos]=="]") { pos++; return 1 }
                if (tok[pos++]!=",") return 0
            }
        }
        function tokenize(line, offset,    rest,n,c,i) {
            i=1
            while (i<=length(line)) {
                rest=substr(line,i)
                c=substr(rest,1,1)
                if (match(rest,/^[ \t\r]+/)) { i+=RLENGTH; continue }
                if (c=="\"") {
                    if (!match(rest,/^"([^"\\[:cntrl:]]|\\(["\\\/bfnrt]|u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]))*"/)) return 0
                    n=RLENGTH
                    add("S", (edit!="" ? substr(rest,1,n) : ""), offset+i, offset+i+n-1)
                } else if (index("{}[],:",c)) {
                    n=1
                    add(c,c,offset+i,offset+i)
                } else {
                    if (!match(rest,/^[-+0-9.eEtruefalsn]+/)) return 0
                    n=RLENGTH
                    add("W",substr(rest,1,n),offset+i,offset+i+n-1)
                }
                i+=n
            }
            return 1
        }
        function quote(s,    out,c) {
            out="\""
            while (match(s,/["\\[:cntrl:]]/)) {
                out=out substr(s,1,RSTART-1)
                c=substr(s,RSTART,1)
                s=substr(s,RSTART+1)
                if (c=="\"" || c=="\\") out=out "\\" c
                else if (c=="\n") out=out "\\n"
                else if (c=="\r") out=out "\\r"
                else if (c=="\t") out=out "\\t"
                else if (c=="\b") out=out "\\b"
                else if (c=="\f") out=out "\\f"
                else exit 2
            }
            return out s "\""
        }
        function unesc(s,    out,c) {
            if (!index(s,"\\")) return s
            out=""
            while (match(s,/\\/)) {
                out=out substr(s,1,RSTART-1)
                c=substr(s,RSTART+1,1)
                if (c=="") exit 2
                s=substr(s,RSTART+2)
                if (c=="\\") out=out "\\"
                else if (c=="n") out=out "\n"
                else if (c=="r") out=out "\r"
                else if (c=="t") out=out "\t"
                else if (c=="b") out=out "\b"
                else if (c=="f") out=out "\f"
                else exit 2
            }
            return out s
        }
        function hex4(s,    i,n) {
            for (i=1; i<=4; i++) n=n*16+index("0123456789abcdef",substr(s,i,1))-1
            return n
        }
        function utf8(n) {
            if (n<128) return sprintf("%c",n)
            if (n<2048) return sprintf("%c%c",192+int(n/64),128+n%64)
            if (n<65536) return sprintf("%c%c%c",224+int(n/4096),128+int(n/64)%64,128+n%64)
            return sprintf("%c%c%c%c",240+int(n/262144),128+int(n/4096)%64,128+int(n/64)%64,128+n%64)
        }
        # Compare escaped and literal spellings of a member name.
        function key_name(s,    i,c,h,n,low,out) {
            if (!index(s,"\\")) return s
            for (i=2; i<length(s); i++) {
                c=substr(s,i,1)
                if (c=="\\") {
                    c=substr(s,++i,1)
                    if (c=="u") {
                        h=tolower(substr(s,i+1,4))
                        n=hex4(h)
                        i+=4
                        if (n>=55296 && n<=56319 && substr(s,i+1,2)=="\\u") {
                            low=hex4(tolower(substr(s,i+3,4)))
                            if (low>=56320 && low<=57343) {
                                n=65536+(n-55296)*1024+low-56320
                                i+=6
                            }
                        }
                        if (n==8 || n==9 || n==10 || n==12 || n==13) {
                            out=out substr(quote(sprintf("%c",n)),2,2)
                            continue
                        }
                        if (n<32 || n==127 || (n>=55296 && n<=57343)) {
                            out=out "\\u" h
                            continue
                        }
                        c=utf8(n)
                        if (c=="\"" || c=="\\") c="\\" c
                    } else if (c!="/") c="\\" c
                }
                out=out c
            }
            return "\"" out "\""
        }
        function cur_tok(t) {
            return (t in rep_kind) ? rep_kind[t] : tok[t]
        }
        function kill_subtree(target,    t, j) {
            for (t=target; t<=end[target]; t++) {
                if (t>target) {
                    dead[t]=1
                    if (t in rep_lit) delete rep_lit[t]
                    if (t in rep_kind) delete rep_kind[t]
                }
                if (ins_n[t]>0) {
                    for (j=1; j<=ins_n[t]; j++) {
                        ins_flat_dead[t,j]=1
                        delete ins_mem[t,ins_name[t,j]]
                    }
                    ins_n[t]=0
                }
            }
        }
        function apply_edit(op, section, subsection, key, s,    obj,depth,name,target,target_ins_o,target_ins_i,k,v,c,ct,o,idx,literal,n,i,items,ic) {
            if (op=="existing" && !initialized) exit (empty_target ? 5 : 1)
            obj=1
            depth=0
            name=quote(key)
            if (section!="") {
                depth=1
                k=quote(section)
                if ((obj,k) in obj_mem) {
                    obj=obj_mem[obj,k]
                    if (obj<0) exit 2
                } else obj=0
                if (subsection!="") {
                    if (!obj || cur_tok(obj)!="{") exit 1
                    depth=2
                    k=quote(subsection)
                    if ((obj,k) in obj_mem) {
                        obj=obj_mem[obj,k]
                        if (obj<0) exit 2
                    } else obj=0
                }
                if (!obj || cur_tok(obj)!="{") exit 1
            }
            target=0
            target_ins_o=0
            target_ins_i=0
            if ((obj,name) in obj_mem) {
                target=obj_mem[obj,name]
                if (target<0) exit 2
            } else if ((obj,name) in ins_mem) {
                target_ins_o=obj
                target_ins_i=ins_mem[obj,name]
            }
            if (section=="" && !target && !target_ins_o) {
                # Flat callers also edit existing keys in consolidated settings.
                # Ignore nested containers with the same name (e.g. Nodes.NODE1).
                c=flat_cnt[name]
                for (i=1; i<=c; i++) {
                    v=flat_tok[name,i]
                    if (dead[v]) continue
                    ct=cur_tok(v)
                    if (ct=="{" || (ct=="[" && op!="array")) continue
                    if (target) exit 2
                    target=v
                }
                c=ins_flat_cnt[name]
                for (i=1; i<=c; i++) {
                    o=ins_flat_obj[name,i]
                    idx=ins_flat_idx[name,i]
                    if (ins_flat_dead[o,idx]) continue
                    ct=ins_kind[o,idx]
                    if (ct=="{" || (ct=="[" && op!="array")) continue
                    if (target || target_ins_o) exit 2
                    target_ins_o=o
                    target_ins_i=idx
                }
            }
            if (op=="existing" && !target && !target_ins_o) exit 1
            if (op=="array") {
                n=split(s,items,/[ \t\r\n]+/)
                literal="["
                for (i=1; i<=n; i++) {
                    if (items[i]=="") continue
                    if (literal!="[") literal=literal ", "
                    literal=literal quote(items[i])
                }
                literal=literal "]"
            } else {
                if (target) {
                    ct=cur_tok(target)
                    if (ct=="{" || ct=="[") exit 2
                } else if (target_ins_o) {
                    if (ins_kind[target_ins_o,target_ins_i]=="[") exit 2
                }
                literal=quote(s)
            }
            if (target) {
                if (end[target]>target) kill_subtree(target)
                rep_lit[target]=literal
                rep_kind[target]=(op=="array" ? "[" : "S")
            } else if (target_ins_o) {
                ins_lit[target_ins_o,target_ins_i]=literal
                ins_kind[target_ins_o,target_ins_i]=(op=="array" ? "[" : "S")
            } else {
                idx=++ins_n[obj]
                ins_name[obj,idx]=name
                ins_lit[obj,idx]=literal
                ins_kind[obj,idx]=(op=="array" ? "[" : "S")
                ins_depth[obj]=depth
                ins_mem[obj,name]=idx
                if (obj!=1) {
                    ic=++ins_flat_cnt[name]
                    ins_flat_obj[name,ic]=obj
                    ins_flat_idx[name,ic]=idx
                }
            }
            initialized=1
        }
        function apply_kv_line(line,    k, v) {
            sub(/^\t+/, "", line)
            sub(/\t+$/, "", line)
            if (line=="") return
            if (match(line, /\t+/)) {
                k=substr(line,1,RSTART-1)
                v=substr(line,RSTART+RLENGTH)
            } else {
                k=line
                v=""
            }
            apply_edit("scalar", "", "", k, v)
        }
        function apply_batch_line(line,    nf, f, op, sec, subsec, key, val_s) {
            nf=split(line, f, "\t")
            if (nf!=5) exit 2
            op=f[1]
            if (op!="scalar" && op!="array" && op!="existing") exit 2
            sec=unesc(f[2])
            subsec=unesc(f[3])
            key=unesc(f[4])
            val_s=unesc(f[5])
            if (key=="" || (sec=="" && subsec!="")) exit 2
            apply_edit(op, sec, subsec, key, val_s)
        }
        function build_inserts(o, closing, pos_b,    j, indent, block) {
            indent=substr("    ",1,2*ins_depth[o])
            block=""
            for (j=1; j<=ins_n[o]; j++) {
                block=block ((j==1 && closing==o+1) ? "" : ",") "\n" indent "  " ins_name[o,j] ": " ins_lit[o,j]
            }
            if (!index(substr(doc,pos_b,first[closing]-pos_b),"\n")) block=block "\n" indent
            return block
        }
        function emit_edits(    t, o, changed, unchanged_rep, out, obuf, on, cursor, pos_b, from, to) {
            changed=0
            for (t in rep_lit) {
                if (rep_lit[t]==substr(doc,first[t],last[end[t]]-first[t]+1)) {
                    unchanged_rep[t]=1
                } else {
                    changed=1
                }
            }
            for (t in unchanged_rep) delete rep_lit[t]
            for (o in ins_n) {
                if (ins_n[o]>0) {
                    ins_at[end[o]]=o
                    changed=1
                }
            }
            if (!changed) {
                if (source!="") exit 4
                return
            }
            # Keep all text outside the selected spans. Every replacement and
            # insertion is a grammar production built from the requested values,
            # emitted in a single left-to-right token scan over immutable offsets.
            out=""; obuf=""; on=0; cursor=1
            for (t=1; t<=nt; t++) {
                if (t in ins_at) {
                    o=ins_at[t]
                    pos_b=last[t-1]+1
                    obuf=obuf substr(doc,cursor,pos_b-cursor) build_inserts(o,t,pos_b)
                    cursor=pos_b
                    if (++on==32) { out=out obuf; obuf=""; on=0 }
                }
                if (t in rep_lit) {
                    from=first[t]
                    to=last[end[t]]+1
                    obuf=obuf substr(doc,cursor,from-cursor) rep_lit[t]
                    cursor=to
                    t=end[t]
                    if (++on==32) { out=out obuf; obuf=""; on=0 }
                }
            }
            doc=out obuf substr(doc,cursor)
        }
        function empty_node_set( max, nodes, known, entry, path, key, slot, t) {
            max=ENVIRON["JSON_STORE_VALUE"]
            if (max !~ /^[1-9][0-9]*$/) return 0
            if ((1,"\"Nodes\"") in obj_mem) {
                nodes=obj_mem[1,"\"Nodes\""]
                if (tok[nodes]!="{") return 0
                known=1
            }
            for (entry in obj_mem) {
                split(entry,path,SUBSEP)
                key=path[2]
                if ((path[1]!=1 && path[1]!=nodes) || key !~ /^"NODE[0-9]+(_IP)?"$/) continue
                slot=substr(key,6)+0
                t=obj_mem[entry]
                if (key !~ /^"NODE[1-9]/ || slot>max || tok[t]!="S" || key_name(val[t]) !~ /^"(none|NONE)?"$/) return 0
                known=1
            }
            return known
        }
        BEGIN {
            source=ENVIRON["JSON_STORE_SOURCE"]
            edit=ENVIRON["JSON_STORE_EDIT"]
            initialized=(source!="")
            empty_target=(ENVIRON["JSON_STORE_TARGET_EMPTY"]=="1")
            is_batch=(edit=="kv" || edit=="batch")
            do_index=(edit!="" && edit!="seed")
            if (source!="") {
                offset=0; buf=""; nb=0
                while ((status=(getline line))>0) {
                    eof=sub(/\002$/, "", line)
                    if (line!="" || !eof) {
                        if (!bad && !tokenize(line,offset)) bad=1
                        if (!bad && edit!="") {
                            offset+=length(line)+1
                            buf=buf line "\n"
                            if (++nb==32) { doc=doc buf; buf=""; nb=0 }
                        }
                    }
                    if (eof) break
                }
                if (!eof || (!is_batch && (getline line)!=0)) exit 3
                if (nb) doc=doc buf
            } else {
                doc=ENVIRON["JSON_STORE_DEFAULTS"] "\n"
                if (doc=="\n") doc="{}\n"
                count=split(doc,lines,"\n")
                offset=0
                for (i=1; i<=count; i++) {
                    if (!tokenize(lines[i],offset)) exit 2
                    offset+=length(lines[i])+1
                }
            }
            pos=1
            if (bad || tok[1]!="{" || !parse_value() || pos!=nt+1) exit 2
            if (edit=="empty-node-set") exit (empty_node_set() ? 0 : 1)
            if (is_batch) {
                beof=0
                while ((status=(getline line))>0) {
                    beof=sub(/\002$/, "", line)
                    if (line!="" || !beof) {
                        if (edit=="kv") apply_kv_line(line)
                        else apply_batch_line(line)
                    }
                    if (beof) break
                }
                if (!beof || (getline line)!=0) exit 3
                emit_edits()
            } else if (edit!="" && edit!="seed") {
                apply_edit(edit, ENVIRON["JSON_STORE_SECTION"], ENVIRON["JSON_STORE_SUBSECTION"], ENVIRON["JSON_STORE_KEY"], ENVIRON["JSON_STORE_VALUE"])
                emit_edits()
            }
            if (edit!="") printf "%s\nMERV_JSON_COMPLETE\n",doc
        }
    '
}

# Public validation entry point for generated JSON artifacts.  Keep the
# contract parser private so existing settings callers retain their current
# interface while runtime publishers can use one shared syntax gate.
json_validate_file() {
    [ "$#" -eq 1 ] || return 1
    _json_contract_validate_file "$1"
}

# Unlike the legacy node list, this checks structured and flat endpoint fields
# before accepting an empty inventory. Missing inventory is inconclusive.
json_settings_node_set_empty() {
    [ -f "$1" ] && [ -s "$1" ] || return 1
    _json_store_parse "$1" empty-node-set "" "" "" "" "${MERV_MAX_NODES:-10}"
}

_json_contract_section_key_present() {
    _jcsp_section="$1"; _jcsp_key="$2"; _jcsp_file="$3"
    awk -v sec="$_jcsp_section" -v key="$_jcsp_key" '
        function delta(s, t) { t=s; gsub(/[^{}]/,"",t); return gsub(/\{/ ,"&",t)-gsub(/\}/,"&",t) }
        { line=$0
          if (!inside && line ~ ("\"" sec "\"[[:space:]]*:[[:space:]]*\\{")) { inside=1; depth+=delta(line) }
          else if (inside) { if (line ~ ("\"" key "\"[[:space:]]*:")) found=1; depth+=delta(line) }
          if (inside && depth<=0) inside=0
        }
        END { exit !found }
    ' "$_jcsp_file" >/dev/null 2>&1
}

_json_contract_section2_key_present() {
    _jc2p_section="$1"; _jc2p_subsection="$2"; _jc2p_key="$3"; _jc2p_file="$4"
    awk -v sec="$_jc2p_section" -v subsec="$_jc2p_subsection" -v key="$_jc2p_key" '
        function delta(s, t) { t=s; gsub(/[^{}]/,"",t); return gsub(/\{/ ,"&",t)-gsub(/\}/,"&",t) }
        { line=$0
          if (!in1 && line ~ ("\"" sec "\"[[:space:]]*:[[:space:]]*\\{")) { in1=1; d1+=delta(line) }
          else if (in1 && !in2) {
              if (line ~ ("\"" subsec "\"[[:space:]]*:[[:space:]]*\\{")) { in2=1; d2+=delta(line) }
              d1+=delta(line)
          } else if (in2) {
              if (line ~ ("\"" key "\"[[:space:]]*:")) found=1
              d2+=delta(line)
          }
          if (in2 && d2<=0) in2=0
          if (in1 && d1<=0) in1=0
        }
        END { exit !found }
    ' "$_jc2p_file" >/dev/null 2>&1
}

json_get_scalar_ext() {
    _jge_key="$1"; _jge_file="$2"
    _json_contract_key_valid "$_jge_key" || return 2
    [ -f "$_jge_file" ] || return 1
    _json_contract_validate_file "$_jge_file" || return 2
    grep -Eq "\"$_jge_key\"[[:space:]]*:" "$_jge_file" 2>/dev/null || return 1
    json_get_scalar "$_jge_key" "$_jge_file"
    return 0
}

json_get_section_value_ext() {
    _jgse_section="$1"; _jgse_key="$2"; _jgse_file="$3"
    _json_contract_key_valid "$_jgse_section" || return 2
    _json_contract_key_valid "$_jgse_key" || return 2
    [ -f "$_jgse_file" ] || return 1
    _json_contract_validate_file "$_jgse_file" || return 2
    _json_contract_section_key_present "$_jgse_section" "$_jgse_key" "$_jgse_file" || return 1
    _jgse_value=$(json_get_section_value "$_jgse_section" "$_jgse_key" "$_jgse_file" 2>/dev/null) || return 3
    printf '%s\n' "$_jgse_value"
}

json_get_section2_value_ext() {
    _jg2_section="$1"; _jg2_subsection="$2"; _jg2_key="$3"; _jg2_file="$4"
    _json_contract_key_valid "$_jg2_section" || return 2
    _json_contract_key_valid "$_jg2_subsection" || return 2
    _json_contract_key_valid "$_jg2_key" || return 2
    [ -f "$_jg2_file" ] || return 1
    _json_contract_validate_file "$_jg2_file" || return 2
    _json_contract_section2_key_present "$_jg2_section" "$_jg2_subsection" "$_jg2_key" "$_jg2_file" || return 1
    _jg2_value=$(json_get_section2_value "$_jg2_section" "$_jg2_subsection" "$_jg2_key" "$_jg2_file" 2>/dev/null) || return 3
    printf '%s\n' "$_jg2_value"
}

json_set_flag_ext() {
    local file="${3:-$SETTINGS_FILE}"
    _json_contract_key_valid "$1" && _json_contract_value_valid "$2" &&
        _json_contract_path_valid "$file" || return 2
    if [ -f "$file" ] && [ ! -s "$file" ]; then return 2; fi
    _json_update_store "$file" "${4:-}" scalar "" "" "$1" "$2"
}

json_set_section_value_ext() {
    local file="${4:-$SETTINGS_FILE}"
    _json_contract_key_valid "$1" && _json_contract_key_valid "$2" &&
        _json_contract_value_valid "$3" && _json_contract_path_valid "$file" || return 2
    _json_update_store "$file" "" existing "$1" "" "$2" "$3"
}

json_set_section2_value_ext() {
    local file="${5:-$SETTINGS_FILE}"
    _json_contract_key_valid "$1" && _json_contract_key_valid "$2" &&
        _json_contract_key_valid "$3" && _json_contract_value_valid "$4" &&
        _json_contract_path_valid "$file" || return 2
    _json_update_store "$file" "" existing "$1" "$2" "$3" "$4"
}

# merv_settings_merge_preserved — Merge scalar user settings into current
# defaults without importing the backup's executable/schema cohort.
#
# The updater and normal backup Restore use the same migration primitive.  The
# source file is treated as data: only quoted scalar values in non-Hardware
# sections are copied, while current defaults, key names, arrays, and nested
# structure remain authoritative.  The caller supplies a private temporary
# root so this helper never writes outside its transaction workspace.
merv_settings_merge_preserved() {
    _msmp_old_file="$1"
    _msmp_new_file="$2"
    _msmp_tmp_root="$3"
    MERV_SETTINGS_MERGE_EXTRACTED=0
    MERV_SETTINGS_MERGE_APPLIED=0

    if [ -L "$_msmp_old_file" ] || {
        [ -e "$_msmp_old_file" ] && [ ! -f "$_msmp_old_file" ]
    }; then
        return 1
    fi
    [ -f "$_msmp_old_file" ] || return 0
    [ -f "$_msmp_new_file" ] && [ ! -L "$_msmp_new_file" ] || return 1
    case "$_msmp_tmp_root" in
        /*) ;;
        *) return 1 ;;
    esac
    [ ! -L "$_msmp_tmp_root" ] && [ -d "$_msmp_tmp_root" ] || return 1

    _msmp_epoch=$(date +%s 2>/dev/null)
    case "$_msmp_epoch" in ''|*[!0-9]*) _msmp_epoch=0 ;; esac
    _msmp_work="$_msmp_tmp_root/.settings-merge.$$.$_msmp_epoch"
    [ ! -e "$_msmp_work" ] && [ ! -L "$_msmp_work" ] || return 1
    mkdir "$_msmp_work" 2>/dev/null || return 1
    _msmp_kv="$_msmp_work/values"

    if ! awk -v out="$_msmp_kv" '
        function net_braces(s,   t, o, c) {
            t = s
            o = gsub("[{]", "", t)
            c = gsub("[}]", "", t)
            return o - c
        }
        function get_name(line,   t) {
            t = line
            sub(/^[[:space:]]*"/, "", t)
            sub(/".*$/, "", t)
            return t
        }
        BEGIN {
            depth=-1
            sec=""; subsec=""
            sec_depth=0; sub_depth=0
            in_hw=0; hw_depth=0
        }
        {
            line=$0

            if (depth==0 && line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*[{]/) {
                sec = get_name(line)
                sec_depth = depth + net_braces(line)
                if (sec == "Hardware") {
                    in_hw = 1
                    hw_depth = sec_depth
                } else {
                    in_hw = 0
                }
                subsec = ""
                sub_depth = 0
            }

            if (!in_hw && sec != "" && depth==1 &&
                line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*[{]/) {
                subsec = get_name(line)
                sub_depth = depth + net_braces(line)
            }

            if (!in_hw && sec != "" &&
                line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*"[^"]*"[[:space:]]*,?[[:space:]]*$/) {
                k = get_name(line)
                v = line
                sub(/^[^:]*:[[:space:]]*"/, "", v)
                sub(/".*$/, "", v)
                if (k !~ /^_/ && k !~ /^BACKUP_[123]$/) {
                    if (depth==1) {
                        printf "%s|%s|%s|%s\n", sec, "", k, v >> out
                    } else if (subsec != "") {
                        printf "%s|%s|%s|%s\n", sec, subsec, k, v >> out
                    }
                }
            }

            depth += net_braces(line)

            if (in_hw && depth < hw_depth) {
                in_hw = 0
                sec = ""
                subsec = ""
            }
            if (subsec != "" && depth < sub_depth) {
                subsec = ""
            }
            if (sec != "" && depth < sec_depth) {
                sec = ""
                subsec = ""
            }
        }
    ' "$_msmp_old_file"; then
        rm -rf "$_msmp_work" 2>/dev/null || :
        return 1
    fi

    _msmp_extracted=$(wc -l < "$_msmp_kv" 2>/dev/null | tr -d ' \t\r\n\v\f')
    case "$_msmp_extracted" in ''|*[!0-9]*) _msmp_extracted=0 ;; esac
    MERV_SETTINGS_MERGE_EXTRACTED="$_msmp_extracted"
    if [ "$_msmp_extracted" -eq 0 ]; then
        rm -rf "$_msmp_work" 2>/dev/null || :
        return 0
    fi

    _msmp_merged="$_msmp_work/settings.merged"
    _msmp_count="$_msmp_work/merged.count"
    if ! awk -F '|' -v count_out="$_msmp_count" '
        function braces(s,   t, o, c) {
            t=s; o=gsub("[{]", "", t); c=gsub("[}]", "", t); return o-c
        }
        function pname(s,   t) {
            t=s; sub(/^[[:space:]]*"/, "", t); sub(/".*$/, "", t); return t
        }
        NR==FNR {
            if (NF >= 4) {
                path=$1 SUBSEP $2 SUBSEP $3
                value=substr($0, length($1)+length($2)+length($3)+4)
                saved[path]=value
            }
            next
        }
        FNR==1 { depth=-1; sec=""; subsec=""; secdepth=0; subdepth=0; inhw=0; hwdepth=0; merged=0 }
        {
            line=$0
            if (depth==0 && line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*[{]/) {
                sec=pname(line); secdepth=depth+braces(line); inhw=(sec=="Hardware"); hwdepth=secdepth; subsec=""
            }
            if (!inhw && sec!="" && depth==1 && line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*[{]/) {
                subsec=pname(line); subdepth=depth+braces(line)
            }
            if (!inhw && sec!="" && line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*"[^"]*"[[:space:]]*,?[[:space:]]*$/) {
                k=pname(line); path=""
                if (k !~ /^_/ && k !~ /^BACKUP_[123]$/) {
                    if (depth==1) path=sec SUBSEP "" SUBSEP k
                    else if (subsec!="") path=sec SUBSEP subsec SUBSEP k
                }
                if (path!="" && path in saved) {
                    match(line,/^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*"/)
                    comma=(line ~ /,[[:space:]]*$/ ? "," : "")
                    line=substr(line,1,RLENGTH) saved[path] "\"" comma
                    merged++
                }
            }
            print line
            depth+=braces($0)
            if (inhw && depth<hwdepth) { inhw=0; sec=""; subsec="" }
            if (subsec!="" && depth<subdepth) subsec=""
            if (sec!="" && depth<secdepth) { sec=""; subsec="" }
        }
        END { print merged+0 > count_out }
    ' "$_msmp_kv" "$_msmp_new_file" > "$_msmp_merged"; then
        rm -rf "$_msmp_work" 2>/dev/null || :
        return 1
    fi
    _msmp_applied=$(tr -d ' \t\r\n\v\f' < "$_msmp_count" 2>/dev/null)
    case "$_msmp_applied" in ''|*[!0-9]*) _msmp_applied=0 ;; esac
    [ "$_msmp_applied" -gt 0 ] || {
        rm -rf "$_msmp_work" 2>/dev/null || :
        return 1
    }
    chmod 644 "$_msmp_merged" 2>/dev/null || {
        rm -rf "$_msmp_work" 2>/dev/null || :
        return 1
    }
    mv -f "$_msmp_merged" "$_msmp_new_file" 2>/dev/null || {
        rm -rf "$_msmp_work" 2>/dev/null || :
        return 1
    }
    MERV_SETTINGS_MERGE_APPLIED="$_msmp_applied"
    rm -rf "$_msmp_work" 2>/dev/null || return 1
    return 0
}

# Strict aliases used by new code and by local contract tests.
json_get_scalar_strict() { json_get_scalar_ext "$@"; }
json_get_section_value_strict() { json_get_section_value_ext "$@"; }
json_get_section2_value_strict() { json_get_section2_value_ext "$@"; }
json_set_flag_strict() { json_set_flag_ext "$@"; }
json_set_section_value_strict() { json_set_section_value_ext "$@"; }
json_set_section2_value_strict() { json_set_section2_value_ext "$@"; }

LIB_JSON_LOADED=1
