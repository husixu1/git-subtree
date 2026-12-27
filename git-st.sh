#!/bin/bash
# git-st.sh: split/join git repositories in subdirectories of this one. `st` is
# short for subtree. The script started as git's own `git subtree`.
#
# Copyright (C) 2009 Avery Pennarun <apenwarr@gmail.com>
# Copyright (C) 2026 Hu Sixu <husixu1@hotmail.com>
#
# Terms in this file:
# - subtree: a directory that is shared with another repository.
# - main repository, main history, main commit: the repository with the
#   directory. A main commit has the files of the subtree in the directory.
# - subtree repository, subtree history, subtree commit: the other repository.
#   A subtree commit has the files of the subtree at the root.
# - split commit: the subtree commit that `split` finds or makes for a main
#   commit.
# - detached commit: a main commit that adds or merges a subtree commit, but
#   has only one parent. The message names the subtree commit.
#
# Function names:
# - gst.<command>: a command, such as gst.split for `git st split`.
# - gst.<namespace>.<name>: a function that other namespaces use too. Each
#   namespace has a section below. Helpers of a command are in the namespace
#   of the command, such as gst.split.read_history.
# - gst.<namespace>.__<name>: a function for this namespace only.
# shellcheck disable=SC2178 # namerefs to arrays look like strings

# Stop with status 126 unless git runs this script from the exec path of git.
gst.__check_installation() {
    local found=false basename="${0##*[/\\]}"
    # Git puts the exec path first in PATH, maybe spelled in another way
    [[ -z "$GIT_EXEC_PATH" || ! -f "$GIT_EXEC_PATH/git-sh-setup" ]] || {
        [[ "$PATH" != "$GIT_EXEC_PATH:"* ]] || found=true
        [[ ! "$GIT_EXEC_PATH" -ef "${PATH%%:*}" ]] || found=true
    }
    ! "$found" || return 0
    cat <<EOF
It looks like either your git installation or your
git-st installation is broken.

Tips:
 - If \`git --exec-path\` does not print the correct path to
   your git install directory, then set the GIT_EXEC_PATH
   environment variable to the correct directory.
 - Make sure that your \`$basename\` file is either in your
   PATH or in your git exec path (\`$(git --exec-path)\`).
 - You should run git-st as \`git ${basename#git-}\`,
   not as \`$basename\`.
EOF
    exit 126
} >&2

# Log =========================================================================

# Print an information, a warning, an error, or a fatal error, which also
# stops the script. Print debug messages only with --debug.
# $@: message
gst.inf() { "$log_quiet" || printf '%s\n' "$*"; }
gst.wrn() { printf 'warning: %s\n' "$*" >&2; }
gst.err() { printf 'error: %s\n' "$*" >&2; }
gst.crt() { printf 'fatal: %s\n' "$*" >&2 && exit 1; }
gst.dbg() { ! "$log_debug" || printf '%*s%s\n' $((indent * 2)) '' "$*" >&2; }

# Show the progress on one line that each call overwrites. With --debug, print
# separate lines, to keep the debug messages readable.
# $@: message
gst.progress() {
    ! "$log_quiet" || return 0
    "$log_debug" || printf '%s\r' "$*" >&2
    ! "$log_debug" || printf 'progress: %s\n' "$*" >&2
}

# gst.util: helpers without git ===============================================

# Get the directory for temporary files. gst.main removes the directory.
# $1: name of the result variable holding the directory
gst.util.get_temp_dir() {
    local -n __res_ref="$1"
    mkdir -p -- "$GIT_DIR/subtree-tmp.$$" ||
        gst.crt "can't create $GIT_DIR/subtree-tmp.$$"
    __res_ref="$GIT_DIR/subtree-tmp.$$"
}

# Remove repeated items from a list, and keep the order.
# $1: name of the result array holding each item once
# ${@:2}: items
gst.util.remove_duplicates() {
    local -n __res_ref="$1"
    __res_ref=()
    local -A seen=()
    local item=''
    for item in "${@:2}"; do
        [[ ! -v seen[$item] ]] || continue
        seen["$item"]=true
        __res_ref+=("$item")
    done
}

# gst.args: options and arguments =============================================

# Convert the arguments to one standard form, e.g. `-P x` to `--prefix=x`.
# Git prints that form as `set -- <arguments>`. For --help and for wrong
# options, git prints the usage and an `exit`.
# $1: name of the result array holding the arguments
# ${@:2}: arguments of `git st`
gst.args.normalize() {
    local -n __res_ref="$1"
    shift
    [[ $# -ne 0 ]] || set -- -h
    local set_command=''
    set_command="$(gst.args.__print_usage_spec |
        git rev-parse --parseopt --stuck-long -- "$@" || echo exit $?)"
    eval "$set_command"
    __res_ref=("$@")
}

# Read the command and all options.
# $1: name of the result dict holding a key for each option, with `_` for `-`,
#     and also: dir, the prefix that gst.main cleans up; command; and
#     arguments_start, the index of the first argument of the command
# ${@:2}: arguments from gst.args.normalize
gst.args.parse() {
    local -n __dic_ref="$1"
    shift
    # Count the options up to `--`, which the command follows. Look for
    # --rejoin, as that decides which other options are allowed.
    local option='' option_count=0 rejoin=false
    for option in "$@"; do
        [[ "$option" != -- ]] || break
        [[ "$option" != --rejoin ]] || rejoin=true
        [[ "$option" != --no-rejoin ]] || rejoin=false
        option_count=$((option_count + 1))
    done
    local command="${*:option_count+2:1}" allowed_groups=''
    gst.args.__get_allowed_groups "$command" "$rejoin" allowed_groups

    gst.args.__set_defaults "${!__dic_ref}"
    __dic_ref["command"]="$command"
    __dic_ref["arguments_start"]=$((option_count + 2))
    local edit_given=false
    for option in "${@:1:option_count}"; do
        gst.args.__store_option "${!__dic_ref}" "$option" "$allowed_groups"
        [[ ! "$option" =~ ^--(no-)?edit$ ]] || edit_given=true
    done

    # Choose --edit or --no-edit if the user gave neither
    "$edit_given" || [[ " $allowed_groups " != *' edit '* ||
        -n "${__dic_ref[message]}" ]] ||
        ! gst.args.__edits_messages_by_default || __dic_ref["edit"]=true
}

# Print the usage and the options, in the format of `git rev-parse --parseopt`.
gst.args.__print_usage_spec() {
    # A backslash at the end joins a line with the next one
    cat <<EOF
git st add   --prefix=<prefix> [-S[=<key-id>]] <commit>
git st add   --prefix=<prefix> [-S[=<key-id>]] <repository> <ref>
git st merge --prefix=<prefix> [-S[=<key-id>]] <commit>
git st split --prefix=<prefix> [-S[=<key-id>]] [<commit>]
git st pull  --prefix=<prefix> [-S[=<key-id>]] <repository> <ref>
git st push  --prefix=<prefix> [-S[=<key-id>]] <repository> <refspec>
git st fetch --prefix=<prefix> <repository> [<ref>]
git st unpack [--prefix=<prefix>] [--stdout] [<commit>...]
git st seal [--prefix=<prefix>] [-S[=<key-id>]] [<commit>]
git st drop-cache [--prefix=<prefix>]
git st version
--
h,help!       show the help
q,quiet!      quiet
d,debug!      show debug messages
P,prefix=     the name of the subdir to split out
 options for 'split' (also: 'push')
allow-modified  split detached commits changed since the merge
annotate=     add a prefix to commit message of new commits
b,branch!=    create a new branch from the split subtree
f,force       move --branch even where it doesn't fast-forward; with \
'fetch', move tags
cache         use the cache of earlier splits (default)
ignore-joins  ignore prior --rejoin commits
onto=         try connecting new tree to an existing one
rejoin        merge the new branch back into HEAD
 options for 'add' and 'merge' (also: 'pull', 'split --rejoin', and \
'push --rejoin')
squash        merge subtree changes as a single commit
detached      merge without a merge commit (default: subtree.detached)
e,edit        edit the commit message (default: in a terminal, without -m)
m,message!=   use the given message as the commit message for the merge commit
S,gpg-sign?key-id   GPG-sign commits. The keyid argument is optional and \
defaults to the committer identity
 options for 'push', 'pull' and 'fetch'
tags          also bring over the tags <prefix>/<tag>
sign-tags     sign signed tags again, which 'push' changes
 options for 'unpack'
stdout!       print the pack of a detached commit
EOF
}

# Get the groups of options that a command allows. gst.args.__get_group
# lists the options of each group.
# $1: command
# $2: true with --rejoin, else false
# $3: name of the result variable holding the groups, separated by blanks
gst.args.__get_allowed_groups() {
    local -n __res_ref="$3"
    # A rejoin runs an add or a merge
    local rejoin_group=''
    ! "$2" || rejoin_group=merge
    case "$1" in
    add | merge) __res_ref='common merge edit' ;;
    pull) __res_ref='common merge edit tags' ;;
    split) __res_ref="common split force $rejoin_group" ;;
    push) __res_ref="common split force tags sign-tags $rejoin_group" ;;
    fetch) __res_ref='common force tags' ;;
    unpack) __res_ref='common unpack' ;;
    seal | drop-cache) __res_ref='common' ;;
    version) __res_ref='' ;;
    *) gst.crt "unknown command '$1'" ;;
    esac
}

# Get the group of an option.
# $1: name of the option, without `--` and `no-`
# $2: name of the result variable holding the group
gst.args.__get_group() {
    local -n __res_ref="$2"
    case "$1" in
    quiet | debug | prefix | gpg-sign) __res_ref=common ;;
    annotate | branch | onto | rejoin) __res_ref='split' ;;
    allow-modified | ignore-joins | cache) __res_ref='split' ;;
    message | squash | detached) __res_ref=merge ;;
    stdout) __res_ref=unpack ;;
    edit | force | tags | sign-tags) __res_ref="$1" ;;
    *) gst.crt "unexpected option: --$1" ;;
    esac
}

# Set the options to their defaults.
# $1: name of the options dict
gst.args.__set_defaults() {
    local -n __dic_ref="$1"
    local name=''
    for name in quiet debug force rejoin ignore_joins allow_modified squash \
        edit stdout tags sign_tags; do
        __dic_ref["$name"]=false
    done
    __dic_ref["cache"]=true
    __dic_ref["detached"]=$(git config --type=bool --default=false \
        subtree.detached) || exit
}

# Store one option. Stop if the command doesn't allow the option.
# $1: name of the options dict
# $2: option: --<name>, --no-<name> or --<name>=<value>
# $3: groups of options that the command allows
gst.args.__store_option() {
    local -n __dic_ref="$1"
    local name="${2#--}" value=true group=''
    [[ "$name" != no-* ]] || value=false
    name="${name#no-}"
    [[ "$name" != *=* ]] || value="${name#*=}"
    name="${name%%=*}"

    gst.args.__get_group "$name" group
    [[ " $3 " == *" $group "* ]] || gst.crt "the '$2' flag does not make" \
        "sense with 'git st ${__dic_ref[command]}'."
    case "$name" in
    # Options with a text are empty after --no-<name>
    prefix | annotate | branch | onto | message)
        [[ "$2" == *=* ]] || value=''
        ;;
    # Git's own commands get this option as it is
    gpg-sign) value="$2" ;;
    esac
    __dic_ref["${name//-/_}"]="$value"
}

# Tell whether to edit messages without --edit, --no-edit and --message. Like
# `git merge`, follow GIT_MERGE_AUTOEDIT, else edit only in a terminal.
gst.args.__edits_messages_by_default() {
    [[ -v GIT_MERGE_AUTOEDIT ]] || {
        [[ -t 0 && -t 1 ]]
        return
    }
    [[ ! "${GIT_MERGE_AUTOEDIT,,}" =~ ^(no|off|false|0|)$ ]]
}

# Stop if the options don't fit together.
# $1: name of the options dict
gst.args.check_combinations() {
    local -n __opts_ref="$1"
    ! "${__opts_ref[sign_tags]}" || "${__opts_ref[tags]}" ||
        gst.crt "--sign-tags needs --tags."
    "${__opts_ref[detached]}" || return 0
    ! "${__opts_ref[squash]}" ||
        gst.crt "--squash doesn't work with detached subtrees;" \
            "use --no-detached."
    ! "${__opts_ref[rejoin]}" ||
        gst.crt "--rejoin doesn't work with detached subtrees;" \
            "use --no-detached."
}

# Stop if the command needs a prefix that isn't given, or needs the directory
# to exist or not to exist.
# $1: command
# $2: prefix, may be empty
gst.args.check_prefix() {
    [[ -n "$2" || "$1" =~ ^(unpack|seal|drop-cache)$ ]] ||
        gst.crt "you must provide the --prefix option."
    case "$1" in
    add) [[ ! -e "$2" ]] || gst.crt "prefix '$2' already exists." ;;
    merge | pull | push) [[ -e "$2" ]] ||
        gst.crt "'$2' does not exist; use 'git st add'" ;;
    esac
}

# Convert a prefix to a path as git writes it: without `./` and without a
# slash at the end.
# $1: prefix, may be empty
# $2: name of the result variable holding the path
gst.args.clean_prefix() {
    local -n __res_ref="$2"
    local path=''
    [[ -z "$1" ]] || path="$(dirname "$1/.")"
    while [[ "$path" == ./?* ]]; do path="${path#./}"; done
    __res_ref="${path//\/.\//\/}"
}

# gst.git: questions to git, and small changes ================================

# Get the id of a commit. Stop if the name isn't that of a commit.
# $1: name of the commit, such as a branch or a hash
# $2: name of the result variable holding the id
gst.git.resolve_commit() {
    local -n __res_ref="$2"
    __res_ref=$(git rev-parse -q --verify "$1^{commit}") ||
        gst.crt "'$1' does not refer to a commit"
}

# Tell whether git knows a name or an id.
# $1: name or id, such as refs/heads/main
gst.git.revision_exists() { git rev-parse "$1" >/dev/null 2>&1; }

# Find out which objects exist. This takes a single call of git.
# $1: name of the result dict with the ids of the existing objects as keys
# ${@:2}: ids of objects
gst.git.find_existing_objects() {
    local -n __dic_ref="$1"
    __dic_ref=()
    local id='' type=''
    while read -r id type; do
        [[ "$type" == missing ]] || __dic_ref["$id"]=true
    done < <(printf '%s\n' "${@:2}" |
        git cat-file --batch-check='%(objectname) %(objecttype)')
    wait "$!" || exit
}

# Get the directory of git with all objects of this repository.
# $1: name of the result variable holding the directory
gst.git.get_objects_dir() {
    local -n __res_ref="$1"
    __res_ref=$(git rev-parse --path-format=absolute --git-path objects) ||
        exit
}

# Tell whether all files of some commits exist here.
# $@: commits
gst.git.have_all_files() {
    local commit=''
    local -a trees=()
    for commit in "$@"; do trees+=("$commit^{tree}"); done
    git rev-list --objects --quiet "${trees[@]}" >/dev/null 2>&1
}

# Get the parents of a commit.
# $1: commit
# $2: name of the result array holding the parents
gst.git.get_parents() {
    local -n __res_ref="$2"
    mapfile -t __res_ref < <(git rev-parse "$1^@")
    wait "$!" || exit
}

# Find the newer one of two commits, i.e. the one with the other in its
# history.
# $1: commit
# $2: other commit
# $3: name of the result variable holding the newer one, empty if neither is
gst.git.find_newer_commit() {
    local -n __res_ref="$3"
    [[ "$1" != "$2" ]] || {
        __res_ref="$1"
        return
    }
    local merge_base=''
    merge_base=$(git merge-base "$1" "$2")
    case "$merge_base" in
    "$1") __res_ref="$2" ;;
    "$2") __res_ref="$1" ;;
    *) __res_ref='' ;;
    esac
}

# Tell whether a branch or a tag contains a commit.
# $1: commit
gst.git.is_on_any_ref() {
    local ref=''
    ref=$(git for-each-ref --count=1 --contains="$1" \
        refs/heads refs/remotes refs/tags)
    [[ -n "$ref" ]]
}

# Get the tree of a commit, i.e. the id of all its files.
# $1: commit
# $2: name of the result variable holding the tree
gst.git.get_root_tree() {
    local -n __res_ref="$2"
    __res_ref=$(git rev-parse --verify "$1^{tree}") || exit
}

# Get the tree without files. Create the object, as git may lack it.
# $1: name of the result variable holding the tree
gst.git.get_empty_tree() {
    local -n __res_ref="$1"
    __res_ref=$(git hash-object -t tree -w --stdin </dev/null) || exit
}

# Get the tree of a directory in a commit.
# $1: commit
# $2: directory
# $3: name of the result variable holding the tree, or an empty text if the
#     commit has no such directory, or has a submodule there
gst.git.get_directory_tree() {
    local -n __res_ref="$3"
    __res_ref=''
    local type='' id=''
    IFS=$' \t' read -r _ type id _ < <(git ls-tree "$1" -- "$2")
    [[ -n "$type" && "$type" != commit ]] || return 0
    [[ "$type" == tree ]] ||
        gst.crt "tree entry is of type $type, expected tree or commit"
    __res_ref="$id"
}

# Stop if a commit lacks the directory of the subtree.
# $1: name of the options dict
# $2: commit
gst.git.require_directory() {
    local -n __opts_ref="$1"
    git cat-file -e "$2:${__opts_ref[dir]}" 2>/dev/null ||
        gst.crt "'${__opts_ref[dir]}' does not exist; use 'git st add'"
}

# Stop if the index or the files differ from HEAD.
gst.git.require_clean_worktree() {
    git diff-index HEAD --exit-code --quiet 2>&1 ||
        gst.crt "working tree has modifications.  Cannot add."
    git diff-index --cached HEAD --exit-code --quiet 2>&1 ||
        gst.crt "index has modifications.  Cannot add."
}

# Stop if a name can't be that of a branch.
# $1: name
gst.git.require_valid_branch_name() {
    git check-ref-format "refs/heads/$1" ||
        gst.crt "'$1' does not look like a ref"
}

# Let the user edit a commit message in the editor, like `git commit`. Stop if
# the user leaves the message empty.
# $1: message to start with
# $2: comment to show below the message
# $3: name of the result variable holding the new message
gst.git.edit_message() {
    local -n __res_ref="$3"
    local file='' edited=''
    # Editors know this file. After an error, the user finds the message there.
    file=$(git rev-parse --git-path COMMIT_EDITMSG) || exit
    {
        printf '%s\n\n' "$1"
        printf '%s\n' "$2" | git stripspace --comment-lines
    } >"$file" || gst.crt "can't write $file"
    git_editor "$file" || gst.crt "the editor failed; the message is in $file"
    edited=$(git stripspace --strip-comments <"$file") || exit
    [[ -n "$edited" ]] || gst.crt "aborted: the commit message is empty"
    __res_ref="$edited"
}

# Print the author, committer and message of a commit, for
# gst.git.commit_tree_as: the name, email and date of both, each on a line.
# $1: commit
# $2 (optional): text to print at the end
gst.git.print_commit_info() {
    git log --no-walk --no-show-signature \
        --pretty=format:"%an%n%ae%n%aD%n%cn%n%ce%n%cD%n%B$2" "$1"
}

# Commit a tree as another author and committer, and print the commit. The
# subshell keeps their names out of later commits.
# $1: tree
# $2: text to put before the message
# $3: option to sign the commit, may be empty
# ${@:4}: parents
# stdin: author, committer and message, from gst.git.print_commit_info
gst.git.commit_tree_as() (
    # Without -r like the original: a backslash in a name must give the same
    # split commits
    # shellcheck disable=SC2162
    {
        read GIT_AUTHOR_NAME
        read GIT_AUTHOR_EMAIL
        read GIT_AUTHOR_DATE
        read GIT_COMMITTER_NAME
        read GIT_COMMITTER_EMAIL
        read GIT_COMMITTER_DATE
    }
    export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_AUTHOR_DATE \
        GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_COMMITTER_DATE
    local parent=''
    local -a options=()
    [[ -z "$3" ]] || options+=("$3")
    for parent in "${@:4}"; do options+=(-p "$parent"); done
    # The rest of stdin is the message
    {
        printf '%s' "$2"
        cat
    } | git commit-tree "${options[@]}" "$1"
)

# gst.state: what a split knows ===============================================

# A split keeps what it knows in one dict, `split_state` of gst.split. Each
# function gets the name of the dict. The keys are:
#   split:<commit>    split commit of a commit
#   absent:<commit>   set for a commit without the subtree
#   tree:<split>      tree of a split commit
#   merged:<commit>   subtree commits that a detached commit merged
#   carried:<commit>  split commit in the message of a detached commit
#   exclude:<commit>  set for a commit to leave out, with its history
#   tip:<commit>      set for a commit that an earlier split started from
#   newest_main       main commit that was split last
#   newest_split      split commit of newest_main
#   empty_tree        tree without files
#   warned            set after a warning about changed parents
#   total, listed, created, late  counters for the progress

# Set the first values of the state.
# $1: name of the state dict
gst.state.init() {
    local -n __state_ref="$1"
    __state_ref+=(["total"]=0 ["listed"]=0 ["created"]=0 ["late"]=0)
    gst.git.get_empty_tree "$1[empty_tree]"
}

# List the commits of one kind of key.
# $1: name of the state dict
# $2: kind of the key, such as split
# $3: name of the result array holding the commits
gst.state.list_commits() {
    local -n __state_ref="$1" __res_ref="$3"
    __res_ref=()
    local key=''
    for key in "${!__state_ref[@]}"; do
        [[ "$key" != "$2":* ]] || __res_ref+=("${key#*:}")
    done
}

# Store the split commit of a commit. Each commit has only one.
# $1: name of the state dict
# $2: commit
# $3: split commit
gst.state.store_split_commit() {
    local -n __state_ref="$1"
    [[ -z "${__state_ref["split:$2"]}" ]] ||
        gst.crt "cache for $2 already exists!"
    __state_ref["split:$2"]="$3"
}

# Get the split commits of some commits. Leave out commits without one.
# $1: name of the state dict
# $2: name of the result array holding the split commits
# ${@:3}: commits
gst.state.get_split_commits() {
    local -n __state_ref="$1" __res_ref="$2"
    __res_ref=()
    local commit='' split=''
    for commit in "${@:3}"; do
        split="${__state_ref["split:$commit"]}"
        [[ -z "$split" ]] || __res_ref+=("$split")
    done
}

# Get the tree of a split commit. Ask git only for commits of earlier splits.
# $1: name of the state dict
# $2: split commit
# $3: name of the result variable holding the tree
gst.state.get_split_tree() {
    local -n __state_ref="$1" __res_ref="$3"
    [[ -n "${__state_ref["tree:$2"]}" ]] ||
        gst.git.get_root_tree "$2" "$1[tree:$2]"
    __res_ref="${__state_ref["tree:$2"]}"
}

# gst.cache: cache of split commits ===========================================

# A split saves the split commit of each commit in a cache. The next split
# reads the cache, and splits only new commits. The result is the same as that
# of a full split: a split commit depends only on the commit, on the split
# commits of the parents, and on the options.
#
# Each cache is a directory `.git/subtree-cache/<options>-<mappings>`:
# - <options> is a hash of the options that change split commits.
# - <mappings> is a hash of the split commits that --onto and the trailers of
#   earlier commits give.
# The directory has these files:
# - map: lines of `<commit> <split commit>`
# - notree: commits without the subtree
# - tips: commits that earlier splits started from
# - prefix: directory of the subtree, for `drop-cache`

# Get the directory of all caches. All worktrees share the directory, as they
# share the refs that protect the split commits.
# $1: name of the result variable holding the directory
gst.cache.get_root() {
    local -n __res_ref="$1"
    local common_dir=''
    common_dir=$(git rev-parse --git-common-dir) || exit
    __res_ref="$common_dir/subtree-cache"
}

# Get the directory of the cache for one split.
# $1: name of the options dict
# $2: name of the state dict, with the split commits from --onto and trailers
# $3: name of the result variable holding the directory
gst.cache.get_dir() {
    local -n __res_ref="$3"
    local options_hash='' mappings_hash='' caches_root=''
    gst.cache.__hash_options "$1" options_hash
    gst.cache.__hash_known_splits "$2" mappings_hash
    gst.cache.get_root caches_root
    __res_ref="$caches_root/$options_hash-$mappings_hash"
}

# Hash the options that change split commits.
# $1: name of the options dict
# $2: name of the result variable holding the hash
gst.cache.__hash_options() {
    local -n __opts_ref="$1" __res_ref="$2"
    # Caches of another major version stay unused
    local onto_ids='' version=''
    gst.version.get version
    local -a onto=()
    read -r -a onto <<<"${__opts_ref[onto]}"
    [[ ${#onto[@]} -eq 0 ]] || onto_ids=$(git rev-parse "${onto[@]}")
    __res_ref=$(printf '%s\n' "${version%%.*}" "${__opts_ref[dir]}" \
        "${__opts_ref[annotate]}" "${__opts_ref[gpg_sign]}" "$onto_ids" \
        "${__opts_ref[ignore_joins]}" | git hash-object --stdin) || exit
}

# Hash the split commits that are known before the split.
# $1: name of the state dict
# $2: name of the result variable holding the hash
gst.cache.__hash_known_splits() {
    local -n __state_ref="$1" __res_ref="$2"
    local -a known_commits=()
    local commit='' lines=''
    gst.state.list_commits "$1" split known_commits
    for commit in "${known_commits[@]}"; do
        lines+="$commit ${__state_ref["split:$commit"]}"$'\n'
    done
    # Sort by bytes, which gives the same hash with every locale
    __res_ref=$(LC_ALL=C sort <<<"$lines" | git hash-object --stdin) || exit
}

# Load a cache into the state. Skip commits that git deleted since then, for
# example old versions of rebased commits.
# $1: directory of the cache
# $2: name of the state dict
gst.cache.load() {
    local -n __state_ref="$2"
    [[ -f "$1/map" ]] || return 0
    local -a map_lines=() absent_commits=() tips=()
    mapfile -t map_lines <"$1/map"
    [[ ! -f "$1/notree" ]] || mapfile -t absent_commits <"$1/notree"
    [[ ! -f "$1/tips" ]] || mapfile -t tips <"$1/tips"
    local -A existing=()
    gst.git.find_existing_objects existing "${map_lines[@]%% *}" \
        "${map_lines[@]#* }" "${absent_commits[@]}" "${tips[@]}"

    # Prefer the split commits that --onto and trailers gave
    local line='' commit='' split=''
    for line in "${map_lines[@]}"; do
        read -r commit split <<<"$line"
        [[ -v existing[$commit] && -v existing[$split] ]] || continue
        [[ -n "${__state_ref["split:$commit"]}" ]] ||
            __state_ref["split:$commit"]="$split"
    done
    for commit in "${absent_commits[@]}"; do
        [[ ! -v existing[$commit] ]] || __state_ref["absent:$commit"]=true
    done
    for commit in "${tips[@]}"; do
        [[ ! -v existing[$commit] ]] || __state_ref["tip:$commit"]=true
    done
}

# Save the state as the cache for the next split.
# $1: directory of the cache
# $2: name of the state dict
# $3: commit that this split started from
# $4: directory of the subtree
gst.cache.save() {
    mkdir -p -- "$1" || gst.crt "can't create new cachedir: $1"
    local file='' error="can't write cache $1"
    local -a tips_to_save=()
    gst.cache.__find_tips_to_save "$2" "$3" tips_to_save
    # Write new files first. A split that runs now never sees half a file.
    gst.cache.__print_split_map "$2" >"$1/map.$$" || gst.crt "$error"
    gst.cache.__print_absent_commits "$2" >"$1/notree.$$" || gst.crt "$error"
    printf '%s\n' "${tips_to_save[@]}" >"$1/tips.$$" || gst.crt "$error"
    printf '%s\n' "$4" >"$1/prefix.$$" || gst.crt "$error"
    for file in map notree tips prefix; do
        mv -f -- "$1/$file.$$" "$1/$file" || gst.crt "$error"
    done
}

# Print a line `<commit> <split commit>` for each commit with a split commit.
# $1: name of the state dict
gst.cache.__print_split_map() {
    local -n __state_ref="$1"
    local -a mapped_commits=()
    local commit=''
    gst.state.list_commits "$1" split mapped_commits
    for commit in "${mapped_commits[@]}"; do
        printf '%s %s\n' "$commit" "${__state_ref["split:$commit"]}" ||
            return 1
    done
}

# Print the commits without the subtree, one per line.
# $1: name of the state dict
gst.cache.__print_absent_commits() {
    local -a absent_commits=()
    gst.state.list_commits "$1" absent absent_commits
    [[ ${#absent_commits[@]} -eq 0 ]] || printf '%s\n' "${absent_commits[@]}"
}

# Find the commits that the next split can leave out with their history. Skip
# commits in the history of another one, and commits on no branch or tag.
# $1: name of the state dict, with the tips of earlier splits
# $2: commit that this split started from
# $3: name of the result array holding the commits
gst.cache.__find_tips_to_save() {
    local -n __res_ref="$3"
    __res_ref=()
    local -a old_tips=() independent_tips=()
    local tip='' output=''
    gst.state.list_commits "$1" tip old_tips
    output=$(git merge-base --independent "$2" "${old_tips[@]}") || exit
    mapfile -t independent_tips <<<"$output"
    for tip in "${independent_tips[@]}"; do
        [[ "$tip" == "$2" ]] || gst.git.is_on_any_ref "$tip" || continue
        __res_ref+=("$tip")
    done
}

# Keep `git gc` from deleting the split commits of a cache. Git keeps commits
# in the reflog of a ref until gc.reflogExpireUnreachable. The ref itself
# points to an empty tree, so `git log --all` doesn't show the split history.
# $1: directory of the cache
# $2: newest split commit
# $3: empty tree
gst.cache.protect_split_commits() {
    local ref="refs/subtree-cache/${1##*/}"
    git update-ref --create-reflog -m 'subtree split' "$ref" "$2" || exit
    git update-ref -m 'subtree split' "$ref" "$3" || exit
}

# Remove old caches: caches unused for 90 days, and all but the 3 newest
# others with the same options. Each rejoin or squash starts a new cache.
# $1: directory of the cache in use
gst.cache.remove_old() {
    local options_hash="${1##*/}" now='' mtime='' cache='' kept=0 old=false
    options_hash="${options_hash%%-*}"
    printf -v now '%(%s)T' -1
    # Go through the caches from new to old
    while read -r mtime cache; do
        cache="${cache%/}"
        [[ "$cache" != "$1" ]] || continue
        old=false
        [[ $((now - mtime)) -lt $((90 * 86400)) ]] || old=true
        [[ "${cache##*/}" != "$options_hash"-* ]] || kept=$((kept + 1))
        [[ "${cache##*/}" != "$options_hash"-* || $kept -le 3 ]] || old=true
        "$old" || continue
        gst.dbg "Removing cache: $cache"
        gst.cache.remove "$cache"
    done < <(stat -c '%Y %n' -- "${1%/*}"/*/ | sort -rn)
}

# Remove a cache and its ref.
# $1: directory of the cache
gst.cache.remove() {
    rm -rf -- "${1:?}" || gst.crt "can't remove the cache: $1"
    git update-ref -d "refs/subtree-cache/${1##*/}" || exit
}

# gst.trailers: trailers of adds, squashes and rejoins ========================

# Three kinds of commits have a trailer `git-subtree-split: <subtree commit>`:
# - An add merges a subtree commit. A second trailer git-subtree-mainline
#   names the main commit before the add.
# - A rejoin merges a split commit. The trailer git-subtree-mainline names the
#   main commit that was split.
# - A squash has the files of a subtree commit, but not its history. A squash
#   has no trailer git-subtree-mainline.

# Read these trailers, from the newest commit to the oldest.
# $1: name of the result array holding
#     `<commit> <subtree commit> [<mainline commit>]` for each commit
# ${@:2}: arguments for `git log`: which commits to search
gst.trailers.__read() {
    local -n __res_ref="$1"
    __res_ref=()
    local key='' value='' commit='' mainline='' subtree_commit=''
    # Print each message between a START and an END line
    while read -r key value _; do
        case "$key" in
        START) commit="$value" mainline='' subtree_commit='' ;;
        git-subtree-mainline:) mainline="$value" ;;
        git-subtree-split:) subtree_commit="$value" ;;
        END)
            [[ -z "$subtree_commit" ]] ||
                __res_ref+=("$commit $subtree_commit $mainline")
            ;;
        esac
    done < <(git log --all-match --no-show-signature \
        --grep='^[[:blank:]]*git-subtree-split:' \
        --pretty=format:'START %H%n%s%n%n%b%nEND%n' "${@:2}")
    wait "$!" || exit
}

# Get the commit that a trailer git-subtree-split names. The trailer can name
# a tag that exists only in the subtree repository.
# $1: value of the trailer
# $2: commit with the trailer
# $3: subtree repository, may be empty
# $4: name of the result variable holding the commit
gst.trailers.__resolve_subtree_commit() {
    local -n __res_ref="$4"
    __res_ref=$(git rev-parse --verify --quiet "$1^{commit}") && return
    local error="could not rev-parse split hash $1 from commit $2"
    [[ -n "$3" ]] || gst.crt "$error"$'\n'"hint: hash might be a tag, try" \
        "fetching it from the subtree repository:"$'\n'"hint:    git fetch" \
        "<subtree-repository> $1"
    git fetch "$3" "$1" >&2
    __res_ref=$(git rev-parse --verify --quiet "$1^{commit}") ||
        gst.crt "$error"
}

# Find the newest squash of the subtree in the history of HEAD. A rejoin
# counts too: the split commit that the rejoin merged is then the squash.
# $1: directory of the subtree
# $2: subtree repository, may be empty
# $3: name of the result variable holding `<squash> <subtree commit>`, empty
#     if there is none
gst.trailers.find_latest_squash() {
    local -n __res_ref="$3"
    __res_ref=''
    gst.dbg "Looking for latest squash (dir=$1, repository=$2)..."
    local -a trailers=()
    gst.trailers.__read trailers --grep="^git-subtree-dir: $1/*\$" \
        -n 1 HEAD
    [[ ${#trailers[@]} -ne 0 ]] || return 0
    local squash='' subtree_commit='' mainline=''
    read -r squash subtree_commit mainline <<<"${trailers[0]}"
    gst.trailers.__resolve_subtree_commit "$subtree_commit" "$squash" "$2" \
        subtree_commit
    [[ -z "$mainline" ]] ||
        squash=$(git rev-parse --verify "$squash^2") || exit
    gst.dbg "Squash found: $squash $subtree_commit"
    __res_ref="$squash $subtree_commit"
}

# Read the split commits that adds, squashes and rejoins give. Exclude the
# history before adds and rejoins from the split.
# $1: name of the options dict
# $2: commit to split
# $3: subtree repository, may be empty
# $4: name of the state dict
gst.trailers.read_earlier_splits() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}"
    gst.dbg "Looking for prior splits..."
    local indent=$((indent + 1))
    # Read only adds with --ignore-joins
    local grep_pattern="^git-subtree-dir: $dir/*\$"
    ! "${__opts_ref[ignore_joins]}" ||
        grep_pattern="^Add '$dir/' from commit '"

    local -a trailers=()
    local line='' commit='' subtree_commit='' mainline=''
    gst.trailers.__read trailers --grep="$grep_pattern" "$2"
    for line in "${trailers[@]}"; do
        read -r commit subtree_commit mainline <<<"$line"
        gst.trailers.__resolve_subtree_commit "$subtree_commit" "$commit" "$3" \
            subtree_commit
        [[ -z "$mainline" ]] || {
            gst.dbg "Prior: $mainline -> $subtree_commit"
            gst.trailers.__store_earlier_split "$dir" "$mainline" \
                "$subtree_commit" "$4"
            continue
        }
        gst.dbg "Squash: $commit from $subtree_commit"
        gst.state.store_split_commit "$4" "$commit" "$subtree_commit"
    done
}

# Store what an add or a rejoin tells about the split.
# $1: directory of the subtree
# $2: mainline commit
# $3: subtree commit
# $4: name of the state dict
gst.trailers.__store_earlier_split() {
    local -n __state_ref="$4"
    # The mainline commit of an add has no subtree yet. A split commit for
    # that commit would make its other branches seem to delete the subtree.
    ! git cat-file -e "$2:$1" 2>/dev/null ||
        gst.state.store_split_commit "$4" "$2" "$3"
    [[ -n "${__state_ref["split:$2"]}" ]] || __state_ref["absent:$2"]=true
    gst.state.store_split_commit "$4" "$3" "$3"
    ! gst.git.revision_exists "$2^" || __state_ref["exclude:$2^"]=true
    ! gst.git.revision_exists "$3^" || __state_ref["exclude:$3^"]=true
}

# gst.message: messages of detached commits ===================================

# A detached commit adds or merges a subtree commit without a second parent.
# The message has this form:
#
#   <text of the message>
#
#   -----BEGIN GIT SUBTREE PACK <length>-----
#   <objects in base64>
#   -----END GIT SUBTREE PACK-----
#
#   git-subtree-dir: <directory>
#   git-subtree-parent: <merged commit>
#   git-subtree-commit: <carried split commit>
#   git-subtree-tree: <tree of the directory>
#
# - The merged commit is the subtree commit that was added or merged. A split
#   takes the merged commit as a second parent.
# - The carried split commit is the split commit of the detached commit
#   itself. A split takes the author, the dates and the message from there.
#   Rewording or rebasing the detached commit then doesn't change the split.
# - The pack has both commits, and the files that the directory lacks. The
#   history of the commits stays out, so git gets a shallow mark for them.
# - The tree tells whether the directory was changed after the merge.
#
# The pack isn't a trailer, as git reads long trailers very slowly.

# Write commits and their files as an armored pack. Leave out the files that
# the main repository has anyway.
# $1: file to write to
# $2: tree with files to leave out
# ${@:3}: subtree commits. Empty arguments are skipped.
gst.message.write_pack() {
    local encoded_length=''
    gst.message.__pack_commits "$1.pack" "$2" "${@:3}"
    base64 -w 76 -- "$1.pack" >"$1.base64" || exit
    # Readers can skip the pack fast with the length
    encoded_length=$(stat -c %s -- "$1.base64") || exit
    {
        printf -- '-----BEGIN GIT SUBTREE PACK %s-----\n' "$encoded_length"
        cat -- "$1.base64"
        printf '%s\n' '-----END GIT SUBTREE PACK-----'
    } >"$1" || gst.crt "can't write $1"
    rm -f -- "${1:?}.pack" "${1:?}.base64"
}

# Pack commits and their files. Stop if the pack is too large for a message.
# $1: file to write to
# $2: tree with files to leave out
# ${@:3}: subtree commits. Empty arguments are skipped.
gst.message.__pack_commits() {
    local commit=''
    local -a commits=() trees=()
    for commit in "${@:3}"; do
        [[ -n "$commit" ]] || continue
        commits+=("$commit")
        trees+=("$commit^{tree}")
    done
    {
        printf '%s\n' "${commits[@]}"
        git rev-list --objects "${trees[@]}" --not "$2"
    } >"$1.objects" || gst.crt "can't list the objects of ${commits[*]}"
    git pack-objects -q --stdout <"$1.objects" >"$1" ||
        gst.crt "can't pack ${commits[*]}"
    rm -f -- "${1:?}.objects"

    local size='' limit=''
    size=$(stat -c %s -- "$1") || exit
    limit=$(git config --type=int --default=10m \
        subtree.detachedPackLimit) || exit
    [[ $size -le $limit ]] || gst.crt "the objects of ${commits[*]} take" \
        "$size bytes, more than subtree.detachedPackLimit ($limit). Merge" \
        "with --no-detached, or raise the limit."
    [[ $size -le 1048576 ]] || gst.wrn "the message carries $size bytes of" \
        "objects of ${commits[*]}"
}

# Write the message of a detached commit.
# $1: file to write to
# $2: text of the message
# $3: file with the armored pack, may be empty
# $4: directory of the subtree
# $5: merged commit
# $6: carried split commit, may be empty
# $7: tree of the directory, empty if not known yet
gst.message.write() {
    {
        printf '%s\n\n' "$2"
        cat -- "$3"
        [[ ! -s "$3" ]] || printf '\n'
        printf '%s\n' "git-subtree-dir: $4" "git-subtree-parent: $5"
        [[ -z "$6" ]] || printf '%s\n' "git-subtree-commit: $6"
        [[ -z "$7" ]] || printf '%s\n' "git-subtree-tree: $7"
    } >"$1" || gst.crt "can't write $1"
}

# Get the length of an armored pack from the BEGIN line.
# $1: line of a message
# $2: name of the result variable holding the length of the base64 text, empty
#     for any other line
gst.message.__get_pack_length() {
    local -n __res_ref="$2"
    __res_ref=''
    [[ ! "$1" =~ ^'-----BEGIN GIT SUBTREE PACK '([0-9]+)-----$ ]] ||
        __res_ref="${BASH_REMATCH[1]}"
}

# Print the pack in the message of a detached commit, decoded.
# $1: commit
# return: 1 if the message has no pack
gst.message.print_pack() {
    local line='' encoded_length='' temp_dir=''
    gst.util.get_temp_dir temp_dir
    rm -f -- "${temp_dir:?}/encoded"
    # A squash of several detached commits has several packs. Take the last.
    while IFS= read -r line; do
        gst.message.__get_pack_length "$line" encoded_length
        [[ -n "$encoded_length" ]] || continue
        head -c "$encoded_length" >"$temp_dir/encoded" || return 1
    done < <(git cat-file commit "$1")
    [[ -f "$temp_dir/encoded" ]] || return 1
    base64 -d -- "$temp_dir/encoded"
}

# Split the message of a commit at the last pack into two files, without the
# pack: `before` and `after`. Without a pack, `after` is empty.
# $1: commit
# $2: directory for the files
gst.message.write_parts() {
    # Count bytes, not characters
    local LC_ALL=C end_line='-----END GIT SUBTREE PACK-----'
    local line='' encoded_length='' position=0 pack_start=0 pack_end=0
    git log -1 --no-show-signature --pretty=format:%B "$1" >"$2/message" ||
        exit
    while IFS= read -r line; do
        gst.message.__get_pack_length "$line" encoded_length
        [[ -z "$encoded_length" ]] || pack_start="$position"
        position=$((position + ${#line} + 1))
        [[ -n "$encoded_length" ]] || continue
        # Jump over the base64 text
        head -c "$encoded_length" >/dev/null || exit
        position=$((position + encoded_length))
        pack_end="$position"
    done <"$2/message"

    # The END line must follow, else the length is wrong
    local found_line=''
    found_line=$(tail -c "+$((pack_end + 1))" -- "$2/message" |
        head -c "${#end_line}") || exit
    [[ $pack_end -ne 0 && "$found_line" == "$end_line" ]] || {
        mv -f -- "$2/message" "$2/before" || exit
        : >"$2/after"
        return
    }
    head -c "$pack_start" -- "$2/message" >"$2/before" || exit
    # Skip the END line and the blank line below
    tail -c "+$((pack_end + ${#end_line} + 3))" -- "$2/message" \
        >"$2/after" || exit
}

# Tell whether a file has a line that starts a pack.
# $1: file
gst.message.__has_pack_line() {
    local text=''
    text=$'\n'"$(<"$1")"
    [[ "$text" == *$'\n-----BEGIN GIT SUBTREE '* ]]
}

# Print the message of a commit without packs, and without the trailers that
# fit only the detached commit itself.
# $1: commit
# $2: true for a detached commit of this subtree, else false
gst.message.print_without_pack() {
    local temp_dir='' line='' in_pack=false
    gst.util.get_temp_dir temp_dir
    gst.message.write_parts "$1" "$temp_dir"
    # Another commit can show a pack as an example. Keep that text.
    "$2" || [[ -s "$temp_dir/after" ]] || {
        cat -- "$temp_dir/before"
        return
    }
    [[ -s "$temp_dir/after" ]] ||
        ! gst.message.__has_pack_line "$temp_dir/before" ||
        gst.crt "the pack in the message of $1 is damaged"
    # Packs of squashed commits are in the first part
    cat -- "$temp_dir/before" "$temp_dir/after" >"$temp_dir/message" || exit
    while IFS= read -r line; do
        [[ "$line" != '-----BEGIN GIT SUBTREE PACK '* ]] || in_pack=true
        "$in_pack" || [[ "$line" =~ ^git-subtree-(tree|commit): ]] ||
            printf '%s\n' "$line"
        [[ "$line" != '-----END GIT SUBTREE PACK-----' ]] || in_pack=false
    done <"$temp_dir/message"
    # The last line can lack a line break
    printf '%s' "$line"
}

# Get the values of a trailer.
# $1: commit
# $2: name of the trailer
# $3: name of the result variable holding the values, separated by blanks
gst.message.get_trailer() {
    local -n __res_ref="$3"
    local format="%(trailers:key=$2,valueonly,separator=%x20)" values=''
    values=$(git log -1 --no-show-signature --format="$format" "$1") || exit
    # Git finds trailers only in the last paragraph. If the user added text
    # below, search all lines after the pack.
    [[ -n "$values" ]] || {
        local temp_dir='' key='' value=''
        gst.util.get_temp_dir temp_dir
        gst.message.write_parts "$1" "$temp_dir"
        while read -r key value; do
            [[ "$key" != "$2:" ]] || values+=" $value"
        done <"$temp_dir/after"
    }
    __res_ref="${values# }"
}

# Stop if the values of a trailer aren't ids of git objects.
# $1: name of the trailer, for the error
# $2: commit with the trailer, for the error
# ${@:3}: values
gst.message.check_trailer_ids() {
    local id=''
    for id in "${@:3}"; do
        [[ "$id" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] ||
            gst.crt "invalid $1 '$id' in commit $2"
    done
}

# Find the detached commits of a subtree with a certain trailer.
# $1: name of the trailer: git-subtree-parent for the merged commits, or
#     git-subtree-commit for the carried split commits
# $2: directory of the subtree, empty for all subtrees
# $3: commit whose history to search
# $4: name of the result dict holding the values of the trailer, separated by
#     blanks, for each detached commit
gst.message.find_detached_commits() {
    local -n __dic_ref="$4"
    __dic_ref=()
    local -a filters=(--grep="^$1: ")
    [[ -z "$2" ]] ||
        filters+=(--grep="^git-subtree-dir: $2/*\$" --all-match)
    local detached_commit='' named_ids=''
    local -a ids=()
    local format="%H %(trailers:key=$1,valueonly,separator=%x20)"
    while read -r detached_commit named_ids; do
        # Search the whole message if git found no trailer
        [[ -n "$named_ids" ]] ||
            gst.message.get_trailer "$detached_commit" "$1" named_ids
        # Without a trailer, the text only mentions the name
        [[ -n "$named_ids" ]] || continue
        read -r -a ids <<<"$named_ids"
        gst.message.check_trailer_ids "$1" "$detached_commit" "${ids[@]}"
        __dic_ref["$detached_commit"]="$named_ids"
    done < <(git log "${filters[@]}" --no-show-signature \
        --format="$format" "$3")
    wait "$!" || exit
}

# Read the merged commits of some detached commits.
# $1: name of the result dict holding the merged commits of each detached
#     commit, separated by blanks
# ${@:2}: detached commits
gst.message.read_merged_commits() {
    local -n __dic_ref="$1"
    __dic_ref=()
    local revision='' commit='' merged=''
    local -a ids=()
    for revision in "${@:2}"; do
        gst.message.get_trailer "$revision" git-subtree-parent merged
        [[ -n "$merged" ]] || gst.crt "'$revision' didn't merge a" \
            "subtree commit without a merge commit"
        commit=$(git rev-parse --verify "$revision^{commit}") || exit
        read -r -a ids <<<"$merged"
        gst.message.check_trailer_ids git-subtree-parent "$commit" "${ids[@]}"
        __dic_ref["$commit"]="$merged"
    done
}

# Stop if the directory was changed after the detached commit was made, for
# example by an amend. Other clones may then lack files for the pack.
# $1: detached commit
# $2: directory of the subtree
# $3: tree of the directory in the commit, may be empty
gst.message.check_sealed_tree() {
    local sealed_tree='' error=''
    gst.message.get_trailer "$1" git-subtree-tree sealed_tree
    [[ -n "$sealed_tree" && "$sealed_tree" != "$3" ]] || return 0
    error="'$2' in detached commit $1 was changed after the"
    error+=" commit was made"
    error+=$'\nhint: move the change into a commit of its own, or, if it is'
    error+=' intended, run'
    error+=$'\nhint: "git st seal" on that commit. After a rebase,'
    error+=' seal all with'
    error+=$'\nhint:    git rebase --exec "git st seal" '"$1^"
    error+=$'\nhint: To split it as it is, use "git st split'
    error+=' --allow-modified".'
    gst.crt "$error"
}

# gst.restore: restore merged commits =========================================

# A clone of the main repository lacks the merged commits, as no parent leads
# to them. A split restores them from the packs in the messages.

# Restore the merged commits that this repository lacks.
# $1: name of a dict with the merged commits of each detached commit,
#     separated by blanks
gst.restore.merged_commits() {
    local -n __merged_by_ref="$1"
    [[ ${#__merged_by_ref[@]} -ne 0 ]] || return 0
    local -a all_merged=() detached_commits=() restored=() merged_commits=()
    local detached_commit=''
    read -r -a all_merged <<<"${__merged_by_ref[*]}"
    gst.restore.__find_detached_commits "$1" detached_commits
    [[ ${#detached_commits[@]} -eq 0 ]] ||
        gst.restore.__unpack_merged_commits "$1" "${detached_commits[@]}"
    for detached_commit in "${detached_commits[@]}"; do
        read -r -a merged_commits <<<"${__merged_by_ref[$detached_commit]}"
        restored+=("${merged_commits[@]}")
    done
    # The history of the restored commits is missing: tell git with a mark
    gst.shallow.update_marks restored "${all_merged[@]}"
}

# Find the detached commits that merged a commit which is missing here.
# $1: name of a dict like that of gst.restore.merged_commits
# $2: name of the result array holding the detached commits
gst.restore.__find_detached_commits() {
    local -n __merged_by_ref="$1" __res_ref="$2"
    __res_ref=()
    local -a all_ids=() ids=()
    local -A existing=()
    local commit='' id='' missing=false
    read -r -a all_ids <<<"${__merged_by_ref[*]}"
    gst.git.find_existing_objects existing "${all_ids[@]}"
    for commit in "${!__merged_by_ref[@]}"; do
        missing=false
        read -r -a ids <<<"${__merged_by_ref[$commit]}"
        for id in "${ids[@]}"; do
            [[ -v existing[$id] ]] || missing=true
        done
        ! "$missing" || __res_ref+=("$commit")
    done
}

# Unpack the merged commits of some detached commits into the repository.
# Unpack into a temporary directory first. A pack that lacks files then leaves
# no broken commits behind.
# $1: name of a dict like that of gst.restore.merged_commits
# ${@:2}: detached commits
gst.restore.__unpack_merged_commits() {
    local -n __merged_by_ref="$1"
    local temp_dir='' objects_dir='' commit=''
    local -a ids=()
    gst.util.get_temp_dir temp_dir
    gst.git.get_objects_dir objects_dir
    local quarantine="$temp_dir/quarantine"
    mkdir -p -- "$quarantine" || exit
    for commit in "${@:2}"; do
        gst.dbg "Restoring the subtree commits of $commit"
        read -r -a ids <<<"${__merged_by_ref[$commit]}"
        (
            export GIT_OBJECT_DIRECTORY="$quarantine"
            export GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects_dir"
            gst.message.print_pack "$commit" >"$temp_dir/unpack.pack" || exit 1
            git unpack-objects -q <"$temp_dir/unpack.pack" || exit 1
            gst.git.have_all_files "${ids[@]}"
        ) || gst.crt "can't restore ${ids[*]}: the pack of commit $commit" \
            "is damaged or lacks objects, e.g. after an amend or a" \
            "rebase."$'\n'"hint: fetch it from the subtree repository: git" \
            "fetch <repository> <ref>"
    done
    gst.restore.__store_quarantined_objects "$quarantine" "${@:2}" ||
        gst.crt "can't store the restored subtree commits"
}

# Copy the objects of a temporary directory into the repository. Leave out the
# carried split commits, as their parents may not exist here yet.
# $1: temporary directory
# ${@:2}: detached commits that the objects are from
# return: 1 if git can't read or store the objects
gst.restore.__store_quarantined_objects() {
    local commit='' carried_ids='' id='' file=''
    local -a ids=()
    local -A carried=()
    for commit in "${@:2}"; do
        gst.message.get_trailer "$commit" git-subtree-commit carried_ids
        read -r -a ids <<<"$carried_ids"
        for id in "${ids[@]}"; do carried["$id"]=true; done
    done
    # Git stores object abcdef... in the file ab/cdef...
    for file in "$1"/[0-9a-f][0-9a-f]/*; do
        id="${file#"$1"/}"
        id="${id/\//}"
        [[ -v carried[$id] ]] || printf '%s\n' "$id"
    done >"$1/objects-to-store" || return 1
    GIT_OBJECT_DIRECTORY="$1" git pack-objects -q --stdout \
        <"$1/objects-to-store" >"$1/store.pack" || return 1
    git unpack-objects -q <"$1/store.pack"
}

# gst.shallow: shallow marks ==================================================

# Git lists commits in the file `shallow` whose parents are missing. Git then
# takes these commits for commits without parents.

# Mark commits as shallow. Remove the marks of other commits if the history is
# complete now, for example after a fetch.
# $1: name of the array of commits to mark
# ${@:2}: commits whose marks to check. Marks of `git clone --depth` stay.
gst.shallow.update_marks() {
    local -n __commits_ref="$1"
    local shallow_file='' commit='' changed=false
    local -A marks=()
    shallow_file=$(git rev-parse --git-path shallow) || exit
    [[ ! -f "$shallow_file" ]] || while read -r commit; do
        [[ -z "$commit" ]] || marks["$commit"]=true
    done <"$shallow_file"

    for commit in "${__commits_ref[@]}"; do
        [[ ! -v marks[$commit] ]] || continue
        marks["$commit"]=true
        changed=true
    done

    local -a marked=() complete=()
    for commit in "${@:2}"; do
        [[ ! -v marks[$commit] ]] || marked+=("$commit")
    done
    [[ ${#marked[@]} -eq 0 ]] ||
        gst.shallow.__find_commits_with_history complete "${marked[@]}"
    for commit in "${complete[@]}"; do
        gst.dbg "History of $commit is complete: unmark it"
        unset "marks[$commit]"
        changed=true
    done
    ! "$changed" || gst.shallow.__write_file "$shallow_file" "${!marks[@]}"
}

# Write the file with the shallow marks. Use the same lock as git.
# $1: file
# ${@:2}: commits. Without commits, remove the file.
gst.shallow.__write_file() {
    # With `set -C`, the redirection fails if the lock exists
    (set -C && : >"$1.lock") 2>/dev/null || gst.crt "can't lock $1"
    [[ $# -gt 1 ]] || {
        rm -f -- "${1:?}" "${1:?}.lock"
        return
    }
    printf '%s\n' "${@:2}" >"$1.lock" || {
        rm -f -- "${1:?}.lock"
        gst.crt "can't write $1.lock"
    }
    mv -f -- "$1.lock" "$1" || {
        rm -f -- "${1:?}.lock"
        gst.crt "can't write $1"
    }
}

# Find the shallow commits whose whole history exists here.
# $1: name of the result array holding the commits
# ${@:2}: commits with a shallow mark
gst.shallow.__find_commits_with_history() {
    local -n __res_ref="$1"
    __res_ref=()
    local -A parents_of=() existing=()
    local -a all_parents=() parents=()
    local shallow_commit='' parent='' all_exist=true
    gst.shallow.__read_hidden_parents parents_of "${@:2}"
    read -r -a all_parents <<<"${parents_of[*]}"
    gst.git.find_existing_objects existing "${all_parents[@]}"
    for shallow_commit in "${!parents_of[@]}"; do
        all_exist=true
        read -r -a parents <<<"${parents_of[$shallow_commit]}"
        for parent in "${parents[@]}"; do
            [[ -v existing[$parent] ]] || all_exist=false
        done
        "$all_exist" || continue
        # Older commits can be missing too. Then rev-list fails.
        git rev-list --quiet "${parents[@]}" >/dev/null 2>&1 || continue
        __res_ref+=("$shallow_commit")
    done
}

# Read the parents of shallow commits. Git's other commands hide the parents,
# so read the commit objects.
# $1: name of the result dict holding the parents of each commit, separated by
#     blanks. Commits without parents are left out.
# ${@:2}: commits
gst.shallow.__read_hidden_parents() {
    local -n __dic_ref="$1"
    __dic_ref=()
    # `read -N` counts bytes only in the locale C
    local LC_ALL=C id='' type='' size='' content='' key='' value=''
    # For each commit, git prints `<id> <type> <size>`, the content, and a
    # line break
    while read -r id type size; do
        [[ "$type" != missing ]] || continue
        read -r -N "$size" content
        read -r
        # The header ends at the first blank line
        while read -r key value; do
            [[ -n "$key" ]] || break
            [[ "$key" != parent ]] || __dic_ref["$id"]+="$value "
        done <<<"$content"
    done < <(printf '%s\n' "${@:2}" | git cat-file --batch)
}

# gst.carried: carried split commits ==========================================

# The parents of a carried split commit may be missing in the repository until
# they are split too. So carried split commits go to a temporary directory.
# These variables make git use the directory:
# - GIT_OBJECT_DIRECTORY: git writes there, and also reads the repository.
# - GIT_NO_REPLACE_OBJECTS=1: git reads the commits without `git replace`.

# Get the temporary directory for carried split commits.
# $1: name of the result variable holding the directory
gst.carried.get_objects_dir() {
    local -n __res_ref="$1"
    local temp_dir='' repository_objects=''
    gst.util.get_temp_dir temp_dir
    __res_ref="$temp_dir/carried"
    [[ ! -f "$temp_dir/carried/info/alternates" ]] || return 0
    mkdir -p -- "$temp_dir/carried/info" || exit
    gst.git.get_objects_dir repository_objects
    printf '%s\n' "$repository_objects" \
        >"$temp_dir/carried/info/alternates" || exit
}

# Unpack a carried split commit into the temporary directory, unless the
# commit exists already.
# $1: detached commit
# $2: carried split commit
gst.carried.unpack() {
    local carried_dir='' temp_dir=''
    gst.carried.get_objects_dir carried_dir
    gst.util.get_temp_dir temp_dir
    ! GIT_OBJECT_DIRECTORY="$carried_dir" GIT_NO_REPLACE_OBJECTS=1 \
        git cat-file -e "$2" 2>/dev/null || return 0
    (
        # `git replace` can replace the detached commit: read it before the
        # export
        gst.message.print_pack "$1" >"$temp_dir/unpack.pack" || exit 1
        export GIT_OBJECT_DIRECTORY="$carried_dir" GIT_NO_REPLACE_OBJECTS=1
        git unpack-objects -q <"$temp_dir/unpack.pack" || exit 1
        git cat-file -e "$2^{commit}" 2>/dev/null
    ) || gst.crt "can't read the split commit $2 from the pack of commit $1:" \
        "it is damaged."$'\n'"hint: to split $1 like any other commit," \
        "remove its trailer git-subtree-commit"
}

# Write the content of a carried split commit to a file.
# $1: carried split commit
# $2: file
gst.carried.__write_content() {
    local carried_dir=''
    gst.carried.get_objects_dir carried_dir
    GIT_OBJECT_DIRECTORY="$carried_dir" GIT_NO_REPLACE_OBJECTS=1 \
        git cat-file commit "$1" >"$2" || exit
}

# Make the split commit of a detached commit from the carried split commit.
# The result is the same commit, with the signature, if the tree and the
# parents are still the same.
# $1: name of the options dict
# $2: name of the state dict
# $3: detached commit
# $4: tree of the split commit
# $5: name of the result variable holding the split commit
# ${@:6}: split commits of the parents
gst.carried.use() {
    local -n __opts_ref="$1" __state_ref="$2" __res_ref="$5"
    local carried="${__state_ref["carried:$3"]}" parent=''
    local -a unique_parents=()
    gst.carried.unpack "$3" "$carried"
    gst.util.remove_duplicates unique_parents "${@:6}"
    for parent in "${unique_parents[@]}"; do
        [[ "$parent" != "$carried" ]] || {
            __res_ref="$carried"
            return
        }
    done

    local temp_dir='' old_header='' new_header="$4 ${unique_parents[*]}"
    local annotation="${__opts_ref[annotate]}"
    gst.util.get_temp_dir temp_dir
    gst.carried.__write_content "$carried" "$temp_dir/carried-commit"
    gst.carried.__read_tree_and_parents "$temp_dir/carried-commit" old_header
    [[ "$old_header" != "$new_header" || -n "$annotation" ]] || {
        # Old commits can break rules that git checks: skip the checks
        __res_ref=$(git hash-object -t commit -w --stdin --literally \
            <"$temp_dir/carried-commit") || exit
        return
    }
    [[ "${old_header#* }" == "${new_header#* }" || -n "$annotation" ]] ||
        gst.carried.__warn_of_changed_parents "$2" "$3" "$carried"
    gst.carried.__copy "$carried" "$4" "$annotation" \
        "${__opts_ref[gpg_sign]}" "$5" "${unique_parents[@]}"
}

# Read the tree and the parents of a commit from the content.
# $1: file with the content
# $2: name of the result variable holding `<tree> <parents>`, all separated by
#     blanks. The blank after the tree is always there.
gst.carried.__read_tree_and_parents() {
    local -n __res_ref="$2"
    local key='' value='' tree_id=''
    local -a parent_ids=()
    while read -r key value; do
        case "$key" in
        tree) tree_id="$value" ;;
        parent) parent_ids+=("$value") ;;
        *) break ;;
        esac
    done <"$1"
    __res_ref="$tree_id ${parent_ids[*]}"
}

# Warn that a carried split commit gets another id. Warn only once: all later
# split commits change too.
# $1: name of the state dict
# $2: detached commit
# $3: carried split commit
gst.carried.__warn_of_changed_parents() {
    local -n __state_ref="$1"
    [[ -z "${__state_ref[warned]}" ]] || return 0
    __state_ref["warned"]=true
    gst.wrn "commit $2 isn't split into $3 again, as its parents in the" \
        "split history changed. Those after it may differ too."
}

# Copy a carried split commit onto other parents or another tree.
# $1: carried split commit
# $2: tree
# $3: text to put before the message
# $4: option to sign the commit, may be empty
# $5: name of the result variable holding the copy
# ${@:6}: parents
gst.carried.__copy() {
    local -n __res_ref="$5"
    local carried_dir='' temp_dir=''
    gst.carried.get_objects_dir carried_dir
    gst.util.get_temp_dir temp_dir
    (
        export GIT_OBJECT_DIRECTORY="$carried_dir" GIT_NO_REPLACE_OBJECTS=1
        gst.git.print_commit_info "$1"
    ) >"$temp_dir/info" || exit
    __res_ref=$(gst.git.commit_tree_as "$2" "$3" "$4" "${@:6}" \
        <"$temp_dir/info") || gst.crt "can't copy commit $1"
}

# Replace the tree of a carried split commit, for `seal`. Remove signatures,
# as they don't fit the new commit. The new commit goes to the temporary
# directory.
# $1: carried split commit
# $2: new tree
# $3: name of the result variable holding the new commit
gst.carried.replace_tree() {
    local -n __res_ref="$3"
    local carried_dir='' temp_dir='' line='' skipping=false
    gst.carried.get_objects_dir carried_dir
    gst.util.get_temp_dir temp_dir
    gst.carried.__write_content "$1" "$temp_dir/carried-commit"
    {
        printf 'tree %s\n' "$2"
        # Copy the header up to the blank line. A header field can go on in
        # indented lines.
        while IFS= read -r line && [[ -n "$line" ]]; do
            [[ "$line" == ' '* ]] || skipping=false
            [[ ! "$line" =~ ^(tree|gpgsig|gpgsig-sha256|mergetag)' ' ]] ||
                skipping=true
            "$skipping" || printf '%s\n' "$line"
        done
        printf '\n'
        cat
    } <"$temp_dir/carried-commit" >"$temp_dir/new-commit" || exit
    __res_ref=$(GIT_OBJECT_DIRECTORY="$carried_dir" git hash-object \
        -t commit -w --stdin --literally <"$temp_dir/new-commit") || exit
}

# gst.squash: squashes ========================================================

# Create a squash: a commit with the files of a subtree commit, but without
# the history.
# $1: name of the options dict
# $2: last squash, empty for the first one
# $3: subtree commit of the last squash, empty for the first one
# $4: subtree commit to squash
# $5: name of the result variable holding the new squash
gst.squash.create() {
    local -n __opts_ref="$1" __res_ref="$5"
    local squashed_tree=''
    local -a options=()
    gst.git.get_root_tree "$4" squashed_tree
    [[ -z "${__opts_ref[gpg_sign]}" ]] || options+=("${__opts_ref[gpg_sign]}")
    [[ -z "$2" ]] || options+=(-p "$2")
    __res_ref=$(gst.squash.__print_message "${__opts_ref[dir]}" "$3" "$4" |
        git commit-tree "${options[@]}" "$squashed_tree") || exit
}

# Print the message of a squash, with a list of the squashed commits.
# $1: directory of the subtree
# $2: subtree commit of the last squash, empty for the first one
# $3: subtree commit to squash
gst.squash.__print_message() {
    local new_id='' old_id=''
    new_id=$(git rev-parse --short "$3")
    [[ -n "$2" ]] ||
        printf '%s\n' "Squashed '$1/' content from commit $new_id"
    [[ -z "$2" ]] || {
        old_id=$(git rev-parse --short "$2")
        printf '%s\n' "Squashed '$1/' changes from $old_id..$new_id" ''
        git log --no-show-signature --pretty=tformat:'%h %s' "$2..$3"
        git log --no-show-signature --pretty=tformat:'REVERT: %h %s' "$3..$2"
    }
    printf '%s\n' '' "git-subtree-dir: $1" "git-subtree-split: $3"
}

# gst.add: command add ========================================================

# Add a commit, or a ref of a repository, as the subtree.
# $1: name of the options dict
# $2: commit, or repository
# $3 (optional): ref of the repository
gst.add() {
    gst.git.require_clean_worktree
    [[ $# -eq 2 || $# -eq 3 ]] || gst.crt "parameters were" \
        "'${*:2}'"$'\n'"Provide either a commit or a repository and commit."
    local revision="$2" added_commit=''
    [[ $# -eq 2 ]] || {
        gst.git.require_valid_branch_name "$3"
        printf '%s\n' "git fetch $2 $3"
        git fetch "$2" "$3" || exit
        revision=FETCH_HEAD
    }
    gst.git.resolve_commit "$revision" added_commit
    gst.add.__commit_subtree "$1" "$added_commit"
}

# Commit a subtree commit as the new directory.
# $1: name of the options dict
# $2: subtree commit
gst.add.__commit_subtree() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" added_commit="$2" head='' temp_dir=''
    gst.git.resolve_commit HEAD head
    gst.util.get_temp_dir temp_dir
    gst.dbg "Adding $dir as '$added_commit'..."
    ! "${__opts_ref[squash]}" || gst.squash.create "$1" '' '' \
        "$added_commit" added_commit

    # Write the message first. An error or an empty message then leaves the
    # index and the files as they were.
    "${__opts_ref[detached]}" || gst.add.__write_message "$1" "$head" \
        "$added_commit" "$temp_dir/add-message"
    ! "${__opts_ref[detached]}" || gst.add.__write_detached_message "$1" \
        "$added_commit" "$temp_dir/add-message"

    # A rejoin adds a directory that exists already
    "${__opts_ref[rejoin]}" ||
        git read-tree --prefix="$dir" "$added_commit" || exit
    git checkout -- "$dir" || exit

    local -a options=()
    [[ -z "${__opts_ref[gpg_sign]}" ]] || options+=("${__opts_ref[gpg_sign]}")
    # HEAD can be the added commit itself. One parent is enough then.
    [[ "$head" == "$2" ]] || options+=(-p "$head")
    "${__opts_ref[detached]}" || options+=(-p "$added_commit")
    local tree='' new_commit=''
    tree=$(git write-tree) || exit
    new_commit=$(git commit-tree "${options[@]}" \
        -F "$temp_dir/add-message" "$tree") || exit
    git reset "$new_commit" || exit
    gst.inf >&2 "Added dir '$dir'"
}

# Write the message of an add with a merge commit. The trailers tell later
# splits which commits were merged.
# $1: name of the options dict
# $2: commit of HEAD
# $3: added subtree commit, or the squash of that commit
# $4: file to write to
gst.add.__write_message() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" squash="${__opts_ref[squash]}" text=''
    gst.add.__make_text "$1" "$3" text
    {
        printf '%s\n' "$text"
        # A squash has trailers of its own. The message of a rejoin has the
        # trailers already.
        "$squash" || "${__opts_ref[rejoin]}" || printf '%s\n' '' \
            "git-subtree-dir: $dir" "git-subtree-mainline: $2" \
            "git-subtree-split: $3"
    } >"$4" || gst.crt "can't write $4"
}

# Write the message of an add without a merge commit.
# $1: name of the options dict
# $2: added subtree commit
# $3: file to write to
gst.add.__write_detached_message() {
    local -n __opts_ref="$1"
    local added_tree='' text='' temp_dir=''
    gst.util.get_temp_dir temp_dir
    gst.git.get_root_tree "$2" added_tree
    # The new directory has all files, so the pack needs only the commit
    gst.message.write_pack "$temp_dir/pack" "$added_tree" "$2"
    gst.add.__make_text "$1" "$2" text
    gst.message.write "$3" "$text" "$temp_dir/pack" \
        "${__opts_ref[dir]}" "$2" '' "$added_tree"
}

# Make the text of the message for an add. Let the user edit the text with
# --edit.
# $1: name of the options dict
# $2: added commit
# $3: name of the result variable holding the text
gst.add.__make_text() {
    local -n __opts_ref="$1" __res_ref="$3"
    local dir="${__opts_ref[dir]}" squash="${__opts_ref[squash]}"
    local new_text="${__opts_ref[message]}" comment=''
    [[ -n "$new_text" ]] || {
        new_text="Add '$dir/' from commit '$2'"
        ! "$squash" || new_text="Merge commit '$2' as '$dir'"
    }
    comment="Enter the commit message for adding '$dir/'. Lines like"
    comment+=$' this\nare left out, and an empty message aborts the add.'
    "$squash" || comment+=$'\nThe trailers of git st are added below it.'
    ! "${__opts_ref[edit]}" ||
        gst.git.edit_message "$new_text" "$comment" new_text
    __res_ref="$new_text"
}

# gst.split: command split ====================================================

# Split the subtree out of the main history, and print the new split commit.
# $1: name of the options dict
# $2 (optional): commit to split, HEAD by default
# $3 (optional): subtree repository, to fetch tags of squashes from
gst.split() {
    local -n __opts_ref="$1"
    [[ $# -le 3 ]] || gst.crt "you must provide exactly one revision," \
        "and optionally a repository.  Got: '${*:2}'"
    local commit_to_split=''
    local -A split_state=()
    gst.git.resolve_commit "${2-HEAD}" commit_to_split
    gst.git.require_directory "$1" "$commit_to_split"
    ! "${__opts_ref[rejoin]}" || gst.git.require_clean_worktree

    gst.dbg "Splitting ${__opts_ref[dir]}..."
    gst.split.read_history "$1" "$commit_to_split" "$3" split_state
    gst.split.run_with_cache "$1" "$commit_to_split" split_state

    local result="${split_state[newest_split]}"
    ! "${__opts_ref[rejoin]}" ||
        gst.split.__rejoin "$1" "${split_state[newest_main]}" "$result"
    [[ -z "${__opts_ref[branch]}" ]] || gst.split.__update_branch \
        "${__opts_ref[branch]}" "$result" "${__opts_ref[force]}"
    printf '%s\n' "$result"
}

# Read what the history tells about the split, before any commit is split.
# $1: name of the options dict
# $2: commit to split
# $3: subtree repository, may be empty
# $4: name of the state dict
gst.split.read_history() {
    local -n __opts_ref="$1"
    # This stops at a damaged pack. Do it before anything is written.
    gst.split.__read_detached_commits "${__opts_ref[dir]}" "$2" "$4"
    gst.state.init "$4"
    gst.split.__read_onto_history "${__opts_ref[onto]}" "$4"
    gst.trailers.read_earlier_splits "$1" "$2" "$3" "$4"
}

# Read the subtree commits and split commits that the messages of detached
# commits name. Restore the subtree commits: a split needs them as parents.
# $1: directory of the subtree
# $2: commit to split
# $3: name of the state dict
gst.split.__read_detached_commits() {
    local -n __state_ref="$3"
    local -A merged_by=() carried_by=()
    local commit=''
    gst.message.find_detached_commits git-subtree-parent "$1" "$2" merged_by
    gst.restore.merged_commits merged_by
    gst.message.find_detached_commits git-subtree-commit "$1" "$2" carried_by
    for commit in "${!merged_by[@]}"; do
        __state_ref["merged:$commit"]="${merged_by[$commit]}"
    done
    for commit in "${!carried_by[@]}"; do
        __state_ref["carried:$commit"]="${carried_by[$commit]}"
    done
}

# Take each commit of --onto as its own split commit: the history of --onto is
# a subtree history already.
# $1: value of --onto, may be empty
# $2: name of the state dict
gst.split.__read_onto_history() {
    [[ -n "$1" ]] || return 0
    gst.dbg "Reading history for --onto=$1..."
    local -a revisions=()
    local commit=''
    read -r -a revisions <<<"$1"
    while read -r commit; do
        gst.dbg "cache: $commit"
        gst.state.store_split_commit "$2" "$commit" "$commit"
    done < <(git rev-list "${revisions[@]}")
    wait "$!" || exit
}

# Take each subtree commit that a detached commit merged as its own split
# commit.
# $1: name of the state dict
gst.split.__store_merged_commits() {
    local -n __state_ref="$1"
    local -a detached_commits=() merged_commits=()
    local detached_commit='' commit=''
    gst.state.list_commits "$1" merged detached_commits
    for detached_commit in "${detached_commits[@]}"; do
        read -r -a merged_commits <<<"${__state_ref["merged:$detached_commit"]}"
        for commit in "${merged_commits[@]}"; do
            [[ -n "${__state_ref["split:$commit"]}" ]] ||
                gst.state.store_split_commit "$1" "$commit" "$commit"
        done
    done
}

# Split the history of a commit, with the help of the cache.
# $1: name of the options dict
# $2: commit to split
# $3: name of the state dict, from gst.split.read_history
gst.split.run_with_cache() {
    local -n __opts_ref="$1" __state_ref="$3"
    # The name of the cache covers only the split commits that are known here
    local cache_dir=''
    gst.cache.get_dir "$1" "$3" cache_dir
    gst.dbg "Using cachedir: $cache_dir"
    "${__opts_ref[cache]}" || rm -rf -- "${cache_dir:?}" ||
        gst.crt "can't delete old cachedir: $cache_dir"
    gst.split.__store_merged_commits "$3"
    gst.cache.load "$cache_dir" "$3"

    gst.split.__split_new_commits "$1" "$2" "$3"
    gst.split.__choose_result "$2" "$3"

    gst.cache.save "$cache_dir" "$3" "$2" "${__opts_ref[dir]}"
    gst.cache.protect_split_commits "$cache_dir" \
        "${__state_ref[newest_split]}" "${__state_ref[empty_tree]}"
    gst.cache.remove_old "$cache_dir"
}

# Split all commits that no earlier split covers, parents first.
# $1: name of the options dict
# $2: commit to split
# $3: name of the state dict
gst.split.__split_new_commits() {
    local -n __state_ref="$3"
    local -a excluded=() tips=() lines=() ids=()
    local line=''
    gst.state.list_commits "$3" exclude excluded
    gst.state.list_commits "$3" tip tips
    # Don't restrict rev-list to the directory of the subtree. Commits of the
    # subtree history have the files at the root, and wouldn't match.
    mapfile -t lines < <(git rev-list --topo-order --reverse --parents "$2" \
        "${excluded[@]/#/^}" "${tips[@]/#/^}")
    wait "$!" || exit
    __state_ref["total"]=${#lines[@]}
    for line in "${lines[@]}"; do
        read -r -a ids <<<"$line"
        gst.split.__count_progress "$3" listed
        gst.split.__split_commit "$1" "$3" "${ids[@]}"
    done

    # Split the commit itself if rev-list left it out
    [[ -z "${__state_ref["split:$2"]}" ]] || return 0
    [[ -z "${__state_ref["absent:$2"]}" ]] || return 0
    gst.git.get_parents "$2" ids
    gst.split.__count_progress "$3" listed
    gst.split.__split_commit "$1" "$3" "$2" "${ids[@]}"
}

# Make sure that newest_split is the result of the split. This is the split
# commit of the given commit, or the last one if that commit has no subtree.
# $1: commit to split
# $2: name of the state dict
gst.split.__choose_result() {
    local -n __state_ref="$2"
    [[ -n "${__state_ref["absent:$1"]}" ]] || {
        __state_ref["newest_main"]="$1"
        __state_ref["newest_split"]="${__state_ref["split:$1"]}"
    }
    [[ -n "${__state_ref[newest_split]}" ]] ||
        gst.crt "no new revisions were found"
}

# Split one commit, and first the parents that have no split commit yet. Store
# the split commit in the state.
# $1: name of the options dict
# $2: name of the state dict
# $3: commit
# ${@:4}: parents of the commit
gst.split.__split_commit() {
    local -n __state_ref="$2"
    local commit="$3" split="${__state_ref["split:$3"]}"
    gst.split.__show_progress "$2"
    gst.dbg "Processing commit: $commit"
    local indent=$((indent + 1))
    [[ -z "$split" ]] || {
        gst.dbg "prior: $split"
        return
    }
    [[ -z "${__state_ref["absent:$commit"]}" ]] || return 0
    gst.split.__count_progress "$2" created

    # The subtree commits that a detached commit merged are parents too
    local -a merged_commits=() split_parents=()
    read -r -a merged_commits <<<"${__state_ref["merged:$commit"]}"
    local -a parents=("${@:4}" "${merged_commits[@]}")
    gst.dbg "parents: ${parents[*]}"
    gst.split.__split_late_parents "$1" "$2" "${parents[@]}"
    gst.state.get_split_commits "$2" split_parents "${parents[@]}"
    gst.dbg "newparents: ${split_parents[*]}"

    local tree=''
    gst.split.__get_tree_to_split "$1" "$2" "$commit" tree "${parents[@]}"
    gst.dbg "tree is: $tree"
    [[ -n "$tree" ]] || {
        # Take commits of the subtree history as their own split commits
        __state_ref["absent:$commit"]=true
        [[ ${#split_parents[@]} -eq 0 ]] ||
            gst.state.store_split_commit "$2" "$commit" "$commit"
        return
    }
    gst.split.__make_split_commit "$1" "$2" "$commit" "$tree" split \
        "${split_parents[@]}"
    gst.dbg "newrev is: $split"
    __state_ref["tree:$split"]="$tree"
    gst.state.store_split_commit "$2" "$commit" "$split"
    __state_ref["newest_main"]="$commit"
    __state_ref["newest_split"]="$split"
}

# Add 1 to a counter of the progress.
# $1: name of the state dict
# $2: counter: listed, created or late
gst.split.__count_progress() {
    local -n __state_ref="$1"
    __state_ref["$2"]=$((__state_ref[$2] + 1))
}

# Show the progress as `<listed>/<total> (<created>) [<late>]`.
# $1: name of the state dict
gst.split.__show_progress() {
    local -n __state_ref="$1"
    local progress="${__state_ref[listed]}/${__state_ref[total]}"
    progress+=" (${__state_ref[created]}) [${__state_ref[late]}]"
    gst.progress "$progress"
}

# Split parents that rev-list left out or lists later.
# $1: name of the options dict
# $2: name of the state dict
# ${@:3}: parents
gst.split.__split_late_parents() {
    local -n __state_ref="$2"
    local indent=$((indent + 1)) parent=''
    local -a grandparents=()
    for parent in "${@:3}"; do
        [[ -z "${__state_ref["split:$parent"]}" ]] || continue
        [[ -z "${__state_ref["absent:$parent"]}" ]] || continue
        gst.dbg "incorrect order: $parent"
        gst.git.get_parents "$parent" grandparents
        gst.split.__count_progress "$2" late
        gst.split.__split_commit "$1" "$2" "$parent" "${grandparents[@]}"
    done
}

# Get the files that the split commit of a commit will have.
# $1: name of the options dict
# $2: name of the state dict
# $3: commit
# $4: name of the result variable holding the tree, empty if the commit gets
#     no split commit
# ${@:5}: parents of the commit
gst.split.__get_tree_to_split() {
    local -n __opts_ref="$1" __state_ref="$2" __res_ref="$4"
    local dir="${__opts_ref[dir]}" directory_tree=''
    local merged="${__state_ref["merged:$3"]}"
    local carried="${__state_ref["carried:$3"]}"
    gst.git.get_directory_tree "$3" "$dir" directory_tree
    # A detached commit with a split commit can have an empty subtree
    [[ -n "$directory_tree" || -z "$carried" ]] ||
        directory_tree="${__state_ref[empty_tree]}"
    [[ -z "$merged$carried" ]] || "${__opts_ref[allow_modified]}" ||
        gst.message.check_sealed_tree "$3" "$dir" "$directory_tree"
    # A main commit that deleted the subtree has an empty subtree
    [[ -n "$directory_tree" ]] ||
        ! gst.split.__comes_after_subtree "$2" "${@:5}" ||
        directory_tree="${__state_ref[empty_tree]}"
    __res_ref="$directory_tree"
}

# Tell whether a commit without the directory is a main commit after commits
# with the subtree. Otherwise the commit is older than the subtree, or belongs
# to the subtree history, which has the files at the root.
# $1: name of the state dict
# ${@:2}: parents of the commit
gst.split.__comes_after_subtree() {
    local -n __state_ref="$1"
    local parent='' split='' found_split=false
    for parent in "${@:2}"; do
        split="${__state_ref["split:$parent"]}"
        [[ -n "$split" ]] || continue
        found_split=true
        ! gst.split.__is_subtree_commit "$1" "$parent" "$split" || return 1
    done
    "$found_split"
}

# Tell whether a commit belongs to the subtree history. Such a commit is its
# own split commit, or has the same files at the root, like a squash.
# $1: name of the state dict
# $2: commit
# $3: split commit of the commit
gst.split.__is_subtree_commit() {
    local -n __state_ref="$1"
    [[ "$2" != "$3" ]] || return 0
    local root_tree='' split_tree=''
    gst.git.get_root_tree "$2" root_tree
    # An empty root tells nothing: a main history can start with one too
    [[ "$root_tree" != "${__state_ref[empty_tree]}" ]] || return 1
    gst.state.get_split_tree "$1" "$3" split_tree
    [[ "$root_tree" == "$split_tree" ]]
}

# Get the split commit of a commit from one of these, in this order: the
# message of a detached commit, a parent with the same files, or a new copy.
# $1: name of the options dict
# $2: name of the state dict
# $3: commit
# $4: tree of the split commit
# $5: name of the result variable holding the split commit
# ${@:6}: split commits of the parents
gst.split.__make_split_commit() {
    local -n __state_ref="$2"
    local merged="${__state_ref["merged:$3"]}" is_detached=true
    local carried="${__state_ref["carried:$3"]}"
    [[ -n "$merged$carried" ]] || is_detached=false
    # After squashing detached commits, the message can name several split
    # commits. None of them fits then.
    [[ -z "$carried" || "$carried" == *' '* ]] || {
        gst.carried.use "$@"
        return
    }
    gst.split.reuse_parent_or_copy "$1" "$2" "$3" "$4" "$5" "$is_detached" \
        "${@:6}"
}

# Take a parent with the same files as the split commit, or else copy the
# commit.
# $1: name of the options dict
# $2: name of the state dict
# $3: commit
# $4: tree of the split commit
# $5: name of the result variable holding the split commit
# $6: true for a detached commit of this subtree, else false
# ${@:7}: split commits of the parents
gst.split.reuse_parent_or_copy() {
    local -n __opts_ref="$1" __res_ref="$5"
    local reusable_parent=''
    gst.split.__find_parent_to_reuse "$2" "$4" reusable_parent "${@:7}"
    [[ -z "$reusable_parent" ]] || {
        __res_ref="$reusable_parent"
        return
    }
    local temp_dir=''
    local -a unique_parents=()
    gst.dbg copy_commit "{$3}" "{$4}" "{${*:7}}"
    gst.util.get_temp_dir temp_dir
    gst.util.remove_duplicates unique_parents "${@:7}"
    gst.split.__print_commit_for_copy "$3" "$6" >"$temp_dir/info" || exit
    __res_ref=$(gst.git.commit_tree_as "$4" "${__opts_ref[annotate]}" \
        "${__opts_ref[gpg_sign]}" "${unique_parents[@]}" \
        <"$temp_dir/info") || gst.crt "can't copy commit $3"
}

# Find a parent with the same files, which can stand for the commit. Don't
# take one if that would lose the history of another parent.
# $1: name of the state dict
# $2: tree of the split commit
# $3: name of the result variable holding the parent, empty if none fits
# ${@:4}: split commits of the parents
gst.split.__find_parent_to_reuse() {
    local -n __res_ref="$3"
    __res_ref=''
    local parent='' parent_tree='' same_parent='' other_parent=''
    for parent in "${@:4}"; do
        gst.state.get_split_tree "$1" "$parent" parent_tree
        [[ "$parent_tree" == "$2" ]] || {
            other_parent="$parent"
            continue
        }
        [[ -n "$same_parent" ]] || same_parent="$parent"
        # Of two parents with the same files, take the newer one
        gst.git.find_newer_commit "$same_parent" "$parent" same_parent
        [[ -n "$same_parent" ]] || return 0
    done
    [[ -n "$same_parent" ]] || return 0

    # Check that the other parent has no history of its own
    local own_commits=0
    [[ -z "$other_parent" ]] || own_commits=$(git rev-list --count \
        "$same_parent..$other_parent") || exit
    [[ $own_commits -ne 0 ]] || __res_ref="$same_parent"
}

# Print the same as gst.git.print_commit_info, but leave the pack of a detached
# commit out of the message.
# $1: commit
# $2: true for a detached commit of this subtree, else false
gst.split.__print_commit_for_copy() {
    local info='' line=''
    # $(...) drops line breaks at the end. Protect them with an x.
    info=$(gst.git.print_commit_info "$1" x) || exit
    info="${info%x}"
    # Other commits can carry the pack of another subtree
    "$2" || [[ "$info" == *$'\n-----BEGIN GIT SUBTREE PACK '* ]] || {
        printf '%s' "$info"
        return
    }
    for _ in {1..6}; do
        IFS= read -r line
        printf '%s\n' "$line"
    done <<<"$info"
    gst.message.print_without_pack "$1" "$2"
}

# Merge the split commit back into HEAD. Without an earlier add, squash or
# rejoin, the rejoin is an add.
# $1: name of the options dict
# $2: main commit that was split
# $3: split commit
gst.split.__rejoin() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" message="${__opts_ref[message]}"
    local latest_squash=''
    gst.dbg "Merging split branch into HEAD..."
    [[ -n "$message" ]] || message="Split '$dir/' into commit '$3'"
    message+=$'\n\n'"git-subtree-dir: $dir"
    message+=$'\n'"git-subtree-mainline: $2"
    message+=$'\n'"git-subtree-split: $3"
    __opts_ref["message"]="$message"
    gst.trailers.find_latest_squash "$dir" '' latest_squash
    [[ -n "$latest_squash" ]] || {
        gst.add "$1" "$3" >&2 || exit
        return
    }
    gst.merge "$1" "$3" >&2 || exit
}

# Create a branch at the split commit, or move the branch there. Without
# --force, move a branch only to newer commits.
# $1: name of the branch
# $2: split commit
# $3: true with --force, else false
gst.split.__update_branch() {
    local ref="refs/heads/$1" action='Created'
    ! gst.git.revision_exists "$ref" || {
        action='Updated'
        git merge-base --is-ancestor "$ref" "$2" || action='Reset'
    }
    [[ "$action" != Reset ]] || "$3" ||
        gst.crt "branch '$1' is not an ancestor of commit '$2'."$'\n'"hint:" \
            "use --force to move the branch anyway."
    git update-ref -m 'subtree split' "$ref" "$2" || exit
    gst.inf >&2 "$action branch '$1'"
}

# gst.merge: command merge ====================================================

# Merge a subtree commit into the directory.
# $1: name of the options dict
# $2: subtree commit
# $3 (optional): subtree repository, to fetch tags of squashes from
gst.merge() {
    local -n __opts_ref="$1"
    [[ $# -eq 2 || $# -eq 3 ]] || gst.crt "you must provide exactly" \
        "one revision, and optionally a repository. Got: '${*:2}'"
    local commit_to_merge=''
    gst.git.resolve_commit "$2" commit_to_merge
    gst.git.require_clean_worktree
    ! "${__opts_ref[squash]}" || gst.merge.__squash_new_commits "$1" \
        "$commit_to_merge" "$3" commit_to_merge
    ! "${__opts_ref[detached]}" || {
        gst.merge.__run_detached "$1" "$commit_to_merge"
        return
    }

    local -a options=(--no-ff "-Xsubtree=${__opts_ref[prefix]}" --no-edit)
    ! "${__opts_ref[edit]}" || options+=(--edit)
    [[ -z "${__opts_ref[message]}" ]] ||
        options+=(--message="${__opts_ref[message]}")
    [[ -z "${__opts_ref[gpg_sign]}" ]] || options+=("${__opts_ref[gpg_sign]}")
    git merge "${options[@]}" "$commit_to_merge"
}

# Squash the commits since the last squash. End the script if there are none.
# $1: name of the options dict
# $2: subtree commit to merge
# $3: subtree repository, may be empty
# $4: name of the result variable holding the squash
gst.merge.__squash_new_commits() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" latest='' old_squash='' old_commit=''
    gst.trailers.find_latest_squash "$dir" "$3" latest
    [[ -n "$latest" ]] ||
        gst.crt "can't squash-merge: '$dir' was never added."
    read -r old_squash old_commit <<<"$latest"
    [[ "$old_commit" != "$2" ]] || {
        gst.inf >&2 "Subtree is already at commit $2."
        exit 0
    }
    gst.squash.create "$1" "$old_squash" "$old_commit" "$2" "$4"
}

# Merge a subtree commit without a merge commit.
#
# Git can merge the subtree commit with the split commit of HEAD, as both have
# the same history. The merged files then replace the directory. The new commit
# has only HEAD as parent.
# $1: name of the options dict
# $2: subtree commit
gst.merge.__run_detached() {
    local -n __opts_ref="$1"
    local temp_dir='' split_of_head='' status=0
    gst.util.get_temp_dir temp_dir
    split_of_head=$(gst.split "$1" HEAD) || exit
    ! git merge-base --is-ancestor "$2" "$split_of_head" || {
        gst.inf >&2 "Already up to date."
        return
    }

    # The status is 1 for conflicts, and larger for errors
    git merge-tree -z --write-tree "$split_of_head" "$2" \
        >"$temp_dir/merge-result" || status=$?
    [[ $status -le 1 ]] ||
        gst.crt "can't merge $2 into '${__opts_ref[dir]}'"
    [[ $status -eq 1 ]] ||
        gst.merge.__commit_detached "$1" "$2" "$split_of_head"
    [[ $status -eq 0 ]] || gst.merge.__stage_detached "$1" "$2"
}

# Get the tree from the result of `git merge-tree -z`.
# $1: file with the result
# $2: name of the result variable holding the tree
gst.merge.__read_merged_tree() {
    local -n __res_ref="$2"
    IFS= read -r -d '' __res_ref <"$1" || gst.crt "can't read $1"
}

# Replace the files of the directory in the tree of HEAD. Leave the index and
# the working tree alone.
# $1: directory
# $2: tree with the new files
# $3: name of the result variable holding the new tree
gst.merge.__replace_directory_of_head() {
    local -n __res_ref="$3"
    local temp_dir=''
    gst.util.get_temp_dir temp_dir
    __res_ref=$(
        export GIT_INDEX_FILE="$temp_dir/index"
        git read-tree HEAD || exit
        git --literal-pathspecs rm -r -q --cached -- "$1" || exit
        git read-tree --prefix="$1/" "$2" || exit
        git write-tree
    ) || exit
}

# Commit a detached merge without conflicts.
# $1: name of the options dict
# $2: merged subtree commit
# $3: split commit of HEAD
gst.merge.__commit_detached() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" text='' carried_split=''
    local temp_dir='' subtree_tree='' main_tree='' new_commit=''
    gst.util.get_temp_dir temp_dir
    gst.merge.__read_merged_tree "$temp_dir/merge-result" subtree_tree
    gst.merge.__replace_directory_of_head "$dir" "$subtree_tree" main_tree

    gst.merge.__make_detached_text "$1" "$2" "${__opts_ref[edit]}" text
    gst.merge.__predict_split_commit "$1" "$text" "$main_tree" \
        "$subtree_tree" "$3" "$2" carried_split
    gst.message.write_pack "$temp_dir/pack" "$subtree_tree" "$2" \
        "$carried_split"
    gst.message.write "$temp_dir/merge-message" "$text" \
        "$temp_dir/pack" "$dir" "$2" "$carried_split" "$subtree_tree"

    local -a options=(-p HEAD)
    [[ -z "${__opts_ref[gpg_sign]}" ]] || options+=("${__opts_ref[gpg_sign]}")
    git read-tree -m -u HEAD "$main_tree" || exit
    new_commit=$(git commit-tree "${options[@]}" \
        -F "$temp_dir/merge-message" "$main_tree") || exit
    git reset -q "$new_commit" || exit
    gst.inf >&2 "Merged '$2' into '$dir'"
}

# Prepare a detached merge with conflicts, like `git merge --squash`. The user
# fixes the conflicts, and commits.
# $1: name of the options dict
# $2: merged subtree commit
gst.merge.__stage_detached() {
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" text='' squash_msg=''
    local temp_dir='' subtree_tree='' main_tree='' old_tree=''
    gst.util.get_temp_dir temp_dir
    gst.merge.__read_merged_tree "$temp_dir/merge-result" subtree_tree
    gst.merge.__replace_directory_of_head "$dir" "$subtree_tree" main_tree

    # The final files aren't known yet. So leave out only files that HEAD has,
    # and write no trailer with the tree.
    gst.git.get_directory_tree HEAD "$dir" old_tree
    gst.merge.__make_detached_text "$1" "$2" false text
    gst.message.write_pack "$temp_dir/pack" "$old_tree" "$2"
    gst.message.write "$temp_dir/merge-message" "$text" \
        "$temp_dir/pack" "$dir" "$2" '' ''

    git read-tree -m -u HEAD "$main_tree" || exit
    gst.merge.__stage_conflicts "$temp_dir/merge-result" "$dir"
    # `git commit` takes the message from this file
    squash_msg=$(git rev-parse --git-path SQUASH_MSG) || exit
    cp -- "$temp_dir/merge-message" "$squash_msg" || exit
    gst.err "automatic merge failed; fix the conflicts in '$dir/', then" \
        "commit the result with 'git commit'."
    exit 1
}

# Make the text of the message for a detached merge.
# $1: name of the options dict
# $2: merged subtree commit
# $3: true to let the user edit the text, else false
# $4: name of the result variable holding the text
gst.merge.__make_detached_text() {
    local -n __opts_ref="$1" __res_ref="$4"
    local dir="${__opts_ref[dir]}" new_text="${__opts_ref[message]}"
    [[ -n "$new_text" ]] || new_text="Merge '$dir/' from commit '$2'"
    local comment="Enter the commit message for merging into '$dir/'. Lines"
    comment+=$' like this\nare left out, and an empty message aborts the'
    comment+=$' merge.\nThe trailers of git st are added below it.'
    ! "$3" || gst.git.edit_message "$new_text" "$comment" new_text
    __res_ref="$new_text"
}

# Get the split commit that a detached merge will have. The merge then carries
# the split commit in the message.
# $1: name of the options dict
# $2: text of the message
# $3: tree of the merge
# $4: tree of the directory in the merge
# $5: split commit of HEAD
# $6: merged subtree commit
# $7: name of the result variable holding the split commit, empty if the split
#     will take one of the two commits
gst.merge.__predict_split_commit() {
    local -n __opts_ref="$1" __res_ref="$7"
    __res_ref=''
    local temp_dir='' trial_merge='' trial_split=''
    local -A split_state
    gst.util.get_temp_dir temp_dir
    # Split a trial merge without a pack: the pack needs the split commit
    gst.message.write "$temp_dir/trial-message" "$2" /dev/null \
        "${__opts_ref[dir]}" "$6" '' ''
    trial_merge=$(git commit-tree "$3" -p HEAD \
        -F "$temp_dir/trial-message") || exit
    # Without a pack, the trial merge is like any other commit: pass `false`
    gst.split.reuse_parent_or_copy "$1" split_state "$trial_merge" "$4" \
        trial_split false "$5" "$6"
    [[ "$trial_split" == "$5" || "$trial_split" == "$6" ]] ||
        __res_ref="$trial_split"
}

# Put the conflicts of a merge into the index, like `git merge`. The index
# then has up to three versions of a file.
# $1: file with the result of `git merge-tree -z`: the tree, then an entry
#     `<mode> <id> <stage>\t<path>` for each version, then an empty entry
# $2: directory of the subtree
gst.merge.__stage_conflicts() {
    local -a entries=()
    local entry='' object_format='' null_id=''
    {
        read -r -d '' _
        while IFS= read -r -d '' entry && [[ -n "$entry" ]]; do
            entries+=("$entry")
        done
    } <"$1"
    object_format=$(git rev-parse --show-object-format) || exit
    printf -v null_id '%040d' 0
    [[ "$object_format" != sha256 ]] || printf -v null_id '%064d' 0
    {
        # Mode 0 removes the version of the file from the merged tree
        for entry in "${entries[@]}"; do
            printf '0 %s\t%s\0' "$null_id" "$2/${entry#*$'\t'}"
        done
        for entry in "${entries[@]}"; do
            printf '%s\t%s\0' "${entry%%$'\t'*}" "$2/${entry#*$'\t'}"
        done
    } | git update-index -z --index-info || exit
}

# gst.tags: tags of the subtree ===============================================

# A tag of the subtree has two forms:
# - In the main repository, the name starts with the directory: lib/v1. The
#   tag points to a main commit. Pushing the tag to the main remote then
#   doesn't push the subtree history.
# - In the subtree repository, the name is v1. The tag points to the split
#   commit of that main commit.
#
# An annotated tag is an object with the name, the commit, the tagger and the
# message. Each form needs an object of its own. The tagger, the date and the
# message stay the same, so the translation gives the same object each time.

# Get the prefix for the tags of a subtree, such as `lib/`. The setting
# subtree.tagPrefix can put more text in front.
# $1: directory of the subtree
# $2: name of the result variable holding the prefix, with a slash at the end
gst.tags.get_prefix() {
    local -n __res_ref="$2"
    local encoded_dir='' configured=''
    gst.tags.__encode_ref_name "$1" encoded_dir
    configured=$(git config --default='' subtree.tagPrefix) || exit
    git check-ref-format "refs/tags/$configured${encoded_dir}/x" ||
        gst.crt "subtree.tagPrefix '$configured' can't start a tag name"
    __res_ref="$configured$encoded_dir/"
}

# Encode a path for the name of a ref: write each character or text that git
# forbids there as %XX. Encode `%` too, so that different paths stay different.
# $1: path
# $2: name of the result variable holding the encoded path
gst.tags.__encode_ref_name() {
    local -n __res_ref="$2"
    local encoded='' char='' i=0
    for ((i = 0; i < ${#1}; i++)); do
        char="${1:i:1}"
        [[ "$char" != [[:cntrl:]\ ~^:?*[\\%] ]] ||
            printf -v char '%%%02X' "'$char"
        encoded+="$char"
    done
    # Git also forbids `..`, `@{`, and parts like `.name` and `name.lock`
    encoded="/$encoded/"
    encoded="${encoded//\/.//%2E}"
    encoded="${encoded//../.%2E}"
    encoded="${encoded//.lock\//%2Elock/}"
    encoded="${encoded//@\{/@%7B}"
    encoded="${encoded#/}"
    __res_ref="${encoded%/}"
}

# Find the split commits of all main commits in a history that have the subtree.
# $1: name of the options dict
# $2: newest main commit of the history
# $3: subtree repository
# $4: name of the result dict holding the split commit of each main commit
gst.tags.map_main_to_split_commits() {
    local -n __dic_ref="$4"
    __dic_ref=()
    local -A known_splits=() with_directory=() split_state
    local -a main_commits=()
    local newest_commit='' commit=''
    gst.git.resolve_commit "$2" newest_commit
    gst.tags.__add_known_splits "$1" "$newest_commit" "$3" known_splits
    gst.tags.__list_main_commits "$newest_commit" \
        "${known_splits[$newest_commit]}" main_commits
    [[ ${#main_commits[@]} -ne 0 ]] || return 0
    gst.tags.__find_commits_with_directory "$1" with_directory \
        "${main_commits[@]}"

    for commit in "${main_commits[@]}"; do
        # Without the directory, only a commit that deleted the subtree
        # counts. Others are squashes, or older than the subtree.
        [[ -v with_directory[$commit] ]] || gst.tags.__is_empty_split \
            split_state "${known_splits[$commit]}" || continue
        # A split leaves out the history before a rejoin. Split the newest
        # commit of that history then.
        [[ -v known_splits[$commit] ]] ||
            gst.tags.__add_known_splits "$1" "$commit" "$3" known_splits
        [[ ! -v known_splits[$commit] ]] ||
            __dic_ref["$commit"]="${known_splits[$commit]}"
    done
}

# Split a commit, and collect all split commits that this gives.
# $1: name of the options dict
# $2: main commit
# $3: subtree repository
# $4: name of the dict to add the split commit of each commit to. Entries that
#     exist already stay.
gst.tags.__add_known_splits() {
    local -n __splits_ref="$4"
    local -A split_state=()
    local -a mapped_commits=()
    local mapped_commit='' split=''
    gst.git.require_directory "$1" "$2"
    gst.split.read_history "$1" "$2" "$3" split_state
    gst.split.run_with_cache "$1" "$2" split_state
    gst.state.list_commits split_state split mapped_commits
    for mapped_commit in "${mapped_commits[@]}"; do
        split="${split_state["split:$mapped_commit"]}"
        [[ -v __splits_ref[$mapped_commit] ]] ||
            __splits_ref["$mapped_commit"]="$split"
    done
}

# List the commits of the main history, newest first. Leave out the subtree
# history, which merges connect to the main history.
# $1: newest main commit
# $2: split commit of that commit
# $3: name of the result array holding the commits
gst.tags.__list_main_commits() {
    local -n __res_ref="$3"
    mapfile -t __res_ref < <(git rev-list --topo-order "$1" "^$2")
    wait "$!" || exit
}

# Find the commits that have the directory of the subtree.
# $1: name of the options dict
# $2: name of the result dict with these commits as keys
# ${@:3}: commits
gst.tags.__find_commits_with_directory() {
    local -n __opts_ref="$1" __dic_ref="$2"
    __dic_ref=()
    local -a types=() all_commits=("${@:3}")
    local commit='' i=0
    # Ask for `<commit>:<directory>` of all commits at once
    mapfile -t types < <(
        for commit in "${all_commits[@]}"; do
            printf '%s\n' "$commit:${__opts_ref[dir]}"
        done | git cat-file --batch-check='%(objecttype)'
    )
    wait "$!" || exit
    for i in "${!all_commits[@]}"; do
        [[ "${types[i]}" != tree ]] || __dic_ref["${all_commits[i]}"]=true
    done
}

# Tell whether a split commit has no files.
# $1: name of a state dict, which keeps the trees for later calls
# $2: split commit, may be empty
gst.tags.__is_empty_split() {
    [[ -n "$2" ]] || return 1
    local split_tree='' no_files=''
    gst.state.get_split_tree "$1" "$2" split_tree
    gst.git.get_empty_tree no_files
    [[ "$split_tree" == "$no_files" ]]
}

# Get the tags of a repository.
# $1: repository
# $2: name of the result dict with two keys for each tag: `id:<name>` holds
#     the id of the tag, and `commit:<name>` holds the tagged commit. For a
#     lightweight tag, both are the same.
gst.tags.list_remote() {
    local -n __dic_ref="$2"
    __dic_ref=()
    local temp_dir='' id='' name=''
    gst.util.get_temp_dir temp_dir
    git ls-remote --tags "$1" >"$temp_dir/remote-tags" || exit
    while IFS=$'\t' read -r id name; do
        name="${name#refs/tags/}"
        # Skip names that have a meaning in a refspec
        [[ "$name" != *[[:cntrl:]\ ~:?*[\\]* ]] || continue
        # A second line `<name>^{}` has the commit of an annotated tag
        __dic_ref["commit:${name%%^*}"]="$id"
        [[ "$name" == *^* ]] || __dic_ref["id:$name"]="$id"
    done <"$temp_dir/remote-tags"
}

# Read an annotated tag.
# $1: id of the tag object
# $2: name of the result dict with these keys, empty if the tag isn't on a
#     commit:
#       header   lines of the header that stay the same, mostly the tagger
#       message  message without the signature
#       signed   true or false
gst.tags.read_object() {
    local -n __dic_ref="$2"
    __dic_ref=()
    local content='' line='' header='' type='' message=''
    # $(...) drops line breaks at the end. Protect them with an x.
    content=$(git cat-file tag "$1" && printf x) || exit
    content="${content%x}"
    # A blank line ends the header
    while IFS= read -r line; do
        case "$line" in
        'type '*) type="${line#type }" ;;
        'tagger '*) header+="$line"$'\n' ;;
        esac
    done <<<"${content%%$'\n\n'*}"
    [[ "$type" == commit ]] || return 0
    content="${content#*$'\n\n'}"
    gst.tags.__remove_signature "$content" message
    __dic_ref["header"]="$header"
    __dic_ref["message"]="$message"
    __dic_ref["signed"]=true
    [[ "$message" != "$content" ]] || __dic_ref["signed"]=false
}

# Remove the signature at the end of the message of a tag.
# $1: message
# $2: name of the result variable holding the message without the signature
gst.tags.__remove_signature() {
    local -n __res_ref="$2"
    local kind='' begin_line='' unsigned=$'\n'"$1"
    for kind in 'PGP SIGNATURE' 'PGP MESSAGE' 'SSH SIGNATURE' \
        'SIGNED MESSAGE'; do
        begin_line=$'\n'"-----BEGIN $kind-----"
        [[ "$unsigned" != *"$begin_line"* ]] ||
            unsigned="${unsigned%"$begin_line"*}"$'\n'
    done
    __res_ref="${unsigned#$'\n'}"
}

# Write a copy of an annotated tag with another commit and another name.
# $1: name of the dict from gst.tags.read_object
# $2: commit
# $3: name of the tag
# $4: name of the result variable holding the id of the new tag object
gst.tags.write_object() {
    local -n __tag_ref="$1" __res_ref="$4"
    __res_ref=$(printf 'object %s\ntype commit\ntag %s\n%s\n%s' \
        "$2" "$3" "${__tag_ref[header]}" "${__tag_ref[message]}" |
        git hash-object -t tag -w --stdin) || exit
}

# gst.fetch: command fetch ====================================================

# Fetch from the subtree repository, without a merge.
# $1: name of the options dict
# $2: subtree repository
# $3 (optional): ref
gst.fetch() {
    local -n __opts_ref="$1"
    [[ $# -eq 2 || $# -eq 3 ]] ||
        gst.crt "you must provide <repository> [<ref>]"
    [[ $# -eq 2 ]] || gst.git.require_valid_branch_name "$3"
    # Tags of the subtree repository need the prefix here: leave them out
    git fetch --no-tags "${@:2}" || exit
    ! "${__opts_ref[tags]}" || gst.fetch.tags "$1" "$2"
}

# Fetch the tags of the subtree repository, and create them here on main
# commits in the history of HEAD.
# $1: name of the options dict
# $2: subtree repository
gst.fetch.tags() {
    local -n __opts_ref="$1"
    local tag_prefix=''
    local -A remote_tags=() split_commits=() main_commits=() decisions=()
    local name=''
    gst.tags.get_prefix "${__opts_ref[dir]}" tag_prefix
    gst.tags.list_remote "$2" remote_tags
    [[ ${#remote_tags[@]} -ne 0 ]] || {
        gst.inf >&2 "'$2' has no tags."
        return
    }
    gst.tags.map_main_to_split_commits "$1" HEAD "$2" split_commits
    gst.fetch.__find_oldest_main_commits split_commits main_commits
    gst.fetch.__decide_about_remote_tags "$tag_prefix" "${__opts_ref[force]}" \
        remote_tags split_commits main_commits decisions
    for name in "${!decisions[@]}"; do
        gst.dbg "Tag $name: ${decisions[$name]}"
    done
    gst.fetch.__create_tags "$2" "$tag_prefix" remote_tags main_commits \
        decisions
    gst.fetch.__report_tags_left_out "$2" "$tag_prefix" decisions
}

# Find the oldest main commit for each split commit. Main commits that don't
# change the subtree have the same split commit as the parent.
# $1: name of the dict from gst.tags.map_main_to_split_commits, for HEAD
# $2: name of the result dict holding the main commit of each split commit
gst.fetch.__find_oldest_main_commits() {
    local -n __splits_ref="$1" __dic_ref="$2"
    __dic_ref=()
    local commit='' split=''
    while read -r commit; do
        split="${__splits_ref[$commit]}"
        # A commit of the subtree history is its own split commit
        [[ -n "$split" && "$split" != "$commit" ]] || continue
        [[ -v __dic_ref[$split] ]] || __dic_ref["$split"]="$commit"
    done < <(git rev-list --topo-order --reverse HEAD)
    wait "$!" || exit
}

# Decide what to do with each tag of the subtree repository.
# $1: prefix of the tags here
# $2: true to move tags that exist here on other commits, else false
# $3: name of the dict from gst.tags.list_remote
# $4: name of the dict with the split commit of each main commit
# $5: name of the dict with the main commit of each split commit
# $6: name of the result dict holding one of these for the name of each tag:
#       keep       the tag exists here on a right commit
#       create     create or move the tag
#       moved      the tag exists here on another commit
#       unmatched  no main commit has the tagged commit as split commit
gst.fetch.__decide_about_remote_tags() {
    local -n __remote_ref="$3" __splits_ref="$4" __main_ref="$5"
    local -n __dic_ref="$6"
    __dic_ref=()
    local -A local_tags=()
    local key='' name='' tagged_commit='' local_commit=''
    gst.fetch.__list_local_tags "$1" local_tags
    for key in "${!__remote_ref[@]}"; do
        [[ "$key" == commit:* ]] || continue
        name="${key#commit:}"
        tagged_commit="${__remote_ref[$key]}"
        local_commit="${local_tags[$name]}"
        [[ -z "$local_commit" ||
            "${__splits_ref[$local_commit]}" != "$tagged_commit" ]] || {
            __dic_ref["$name"]=keep
            continue
        }
        __dic_ref["$name"]=create
        [[ -z "$local_commit" ]] || "$2" || __dic_ref["$name"]=moved
        [[ -v __main_ref[$tagged_commit] ]] || __dic_ref["$name"]=unmatched
    done
}

# Get the tags of the subtree in this repository.
# $1: prefix of the tags
# $2: name of the result dict holding the tagged commit for each name. The
#     names have no prefix.
gst.fetch.__list_local_tags() {
    local -n __dic_ref="$2"
    __dic_ref=()
    local name='' id='' commit='' refs="refs/tags/$1"
    while read -r name id commit; do
        # Only annotated tags have a third field
        __dic_ref["${name#"$refs"}"]="${commit:-$id}"
    done < <(git for-each-ref "$refs" \
        --format='%(refname) %(objectname) %(*objectname)')
    wait "$!" || exit
}

# List the tags with a certain decision, in the order of versions.
# $1: name of the dict from gst.fetch.__decide_about_remote_tags
# $2: decision
# $3: name of the result array holding the names
gst.fetch.__list_tags_by_decision() {
    local -n __decisions_ref="$1" __res_ref="$3"
    __res_ref=()
    local name=''
    local -a names=()
    for name in "${!__decisions_ref[@]}"; do
        [[ "${__decisions_ref[$name]}" != "$2" ]] || names+=("$name")
    done
    [[ ${#names[@]} -eq 0 ]] || mapfile -t __res_ref < <(
        printf '%s\n' "${names[@]}" | LC_ALL=C sort -V
    )
}

# Create the tags with the decision `create`, all at once.
# $1: subtree repository
# $2: prefix of the tags here
# $3: name of the dict from gst.tags.list_remote
# $4: name of the dict with the main commit of each split commit
# $5: name of the dict from gst.fetch.__decide_about_remote_tags
gst.fetch.__create_tags() {
    local -n __remote_ref="$3" __main_ref="$4"
    local -a tag_names=() unsigned=()
    local -A tag_object=()
    local name='' id='' split_commit='' main_commit='' temp_dir=''
    gst.util.get_temp_dir temp_dir
    gst.fetch.__list_tags_by_decision "$5" create tag_names
    gst.fetch.__fetch_tag_objects "$1" "$3" "${tag_names[@]}"
    for name in "${tag_names[@]}"; do
        id="${__remote_ref["id:$name"]}"
        split_commit="${__remote_ref["commit:$name"]}"
        main_commit="${__main_ref[$split_commit]}"
        # Translate the object of an annotated tag
        [[ "$id" == "$split_commit" ]] || {
            gst.tags.read_object "$id" tag_object
            [[ ${#tag_object[@]} -ne 0 ]] || {
                gst.wrn "skipping tag '$name', which is a tag of a tag"
                continue
            }
            ! "${tag_object[signed]}" || unsigned+=("$2$name")
            gst.tags.write_object tag_object "$main_commit" "$2$name" id
        }
        [[ "$id" != "$split_commit" ]] || id="$main_commit"
        printf 'update refs/tags/%s %s\n' "$2$name" "$id" >&3 || exit
        gst.inf >&2 "Tagged $main_commit as '$2$name'"
    done 3>"$temp_dir/tag-updates"
    git update-ref --stdin <"$temp_dir/tag-updates" || exit
    [[ ${#unsigned[@]} -eq 0 ]] || gst.wrn "these tags lost their" \
        "signatures, which fit only the split commits: ${unsigned[*]}"
}

# Fetch the objects of annotated tags, without creating refs.
# $1: subtree repository
# $2: name of the dict from gst.tags.list_remote
# ${@:3}: names of the tags to fetch
gst.fetch.__fetch_tag_objects() {
    local -n __remote_ref="$2"
    local -a refs=()
    local name='' id='' tagged_commit=''
    for name in "${@:3}"; do
        id="${__remote_ref["id:$name"]}"
        tagged_commit="${__remote_ref["commit:$name"]}"
        [[ "$id" == "$tagged_commit" ]] || refs+=("refs/tags/$name")
    done
    [[ ${#refs[@]} -eq 0 ]] || git fetch -q --no-tags \
        --no-write-fetch-head "$1" "${refs[@]}" || exit
}

# Report the tags that weren't created. Stop with an error if some of them
# exist here on other commits.
# $1: subtree repository
# $2: prefix of the tags here
# $3: name of the dict from gst.fetch.__decide_about_remote_tags
gst.fetch.__report_tags_left_out() {
    local -a unmatched=() moved=()
    gst.fetch.__list_tags_by_decision "$3" unmatched unmatched
    gst.fetch.__list_tags_by_decision "$3" moved moved
    [[ ${#unmatched[@]} -eq 0 ]] || gst.inf >&2 "No commit of HEAD's history" \
        "splits into these tags of '$1': ${unmatched[*]}"
    [[ ${#moved[@]} -eq 0 ]] || {
        moved=("${moved[@]/#/$2}")
        gst.crt "these tags exist on other commits:" \
            "${moved[*]}"$'\n'"hint: use --force to move them."
    }
}

# gst.pull: command pull ======================================================

# Fetch a ref of the subtree repository and merge the ref.
# $1: name of the options dict
# $2: subtree repository
# $3: ref
gst.pull() {
    local -n __opts_ref="$1"
    local status=0
    [[ $# -eq 3 ]] || gst.crt "you must provide <repository> <ref>"
    gst.git.require_clean_worktree
    gst.git.require_valid_branch_name "$3"
    git fetch "$2" "$3" || exit
    # The merge can end the script. The subshell keeps this function running.
    (gst.merge "$1" FETCH_HEAD "$2") || status=$?
    "${__opts_ref[tags]}" || exit "$status"
    # Tags need the merged commits
    [[ $status -eq 0 ]] || {
        gst.err "no tags fetched. After the merge is committed, run" \
            "'git st fetch --tags'."
        exit "$status"
    }
    gst.fetch.tags "$1" "$2"
}

# gst.push: command push ======================================================

# Split the subtree, and push the split commit to the subtree repository.
# $1: name of the options dict
# $2: subtree repository
# $3: refspec [+][<commit>:]<branch>. The default commit is HEAD.
gst.push() {
    local -n __opts_ref="$1"
    [[ $# -eq 3 ]] || gst.crt "you must provide <repository> <refspec>"
    [[ -e "${__opts_ref[dir]}" ]] || gst.crt "'${__opts_ref[dir]}' must" \
        "already exist. Try 'git st add'."
    local refspec="${3#+}" revision=HEAD main_commit='' split_commit=''
    local branch="${refspec#*:}" force=''
    [[ "$branch" == "$refspec" ]] || revision="${refspec%%:*}"
    [[ "$3" != +* ]] || force=+
    gst.git.require_valid_branch_name "$branch"
    gst.git.resolve_commit "$revision" main_commit

    printf '%s\n' "git push using:  $2 $refspec"
    split_commit=$(gst.split "$1" "$main_commit" "$2") || exit 1
    local -a tag_refspecs=() options=()
    ! "${__opts_ref[tags]}" ||
        gst.push.__make_tag_refspecs "$1" "$main_commit" "$2" tag_refspecs
    # Push the branch and all tags, or nothing
    [[ ${#tag_refspecs[@]} -eq 0 ]] || options+=(--atomic)
    git push "${options[@]}" "$2" \
        "$force$split_commit:refs/heads/$branch" "${tag_refspecs[@]}"
}

# Make refspecs that push the tags of the subtree. Stop before anything is
# pushed if a tag can't be pushed.
# $1: name of the options dict
# $2: main commit that is pushed
# $3: subtree repository
# $4: name of the result array holding the refspecs
gst.push.__make_tag_refspecs() {
    local -n __opts_ref="$1" __res_ref="$4"
    __res_ref=()
    local tag_prefix=''
    local -a pushable_tags=() new_tags=()
    gst.tags.get_prefix "${__opts_ref[dir]}" tag_prefix
    gst.push.__list_pushable_tags "$tag_prefix" "$2" pushable_tags
    [[ ${#pushable_tags[@]} -ne 0 ]] || return 0
    gst.push.__find_split_of_tags "$1" "$2" "$3" "$tag_prefix" pushable_tags
    gst.push.__find_new_tags "$3" pushable_tags new_tags
    gst.push.__translate_tags "${__opts_ref[sign_tags]}" "$tag_prefix" \
        "$4" "${new_tags[@]}"
}

# List the tags of the subtree in the history of a commit. Warn about others.
# $1: prefix of the tags
# $2: main commit
# $3: name of the result array holding `<name> <id> <type> <commit>` for each
#     tag. The name has no prefix, the type is tag or commit.
gst.push.__list_pushable_tags() {
    local -n __res_ref="$3"
    __res_ref=()
    local temp_dir='' ref_prefix="refs/tags/$1" name='' id='' type='' commit=''
    local -A in_history=()
    local -a outside=()
    gst.util.get_temp_dir temp_dir
    git for-each-ref --merged="$2" --format='%(refname)' "$ref_prefix" \
        >"$temp_dir/tags-in-history" || exit
    while read -r name; do
        in_history["$name"]=true
    done <"$temp_dir/tags-in-history"

    local format='%(refname) %(objectname) %(objecttype) %(*objectname)'
    git for-each-ref --format="$format" "$ref_prefix" >"$temp_dir/tags" || exit
    while read -r name id type commit; do
        [[ -v in_history[$name] ]] || {
            outside+=("${name#refs/tags/}")
            continue
        }
        # A lightweight tag is the id of the commit
        [[ "$type" == tag ]] || commit="$id"
        __res_ref+=("${name#"$ref_prefix"} $id $type $commit")
    done <"$temp_dir/tags"
    [[ ${#outside[@]} -eq 0 ]] || gst.wrn "these tags aren't in the history" \
        "of the pushed commit, and stay here: ${outside[*]}"
}

# Replace the main commit of each tag by the split commit. Remove tags without
# a split commit, and tags of another subtree, with a warning.
# $1: name of the options dict
# $2: main commit that is pushed
# $3: subtree repository
# $4: prefix of the tags
# $5: name of the array from gst.push.__list_pushable_tags to change
gst.push.__find_split_of_tags() {
    local -n __opts_ref="$1" __tags_ref="$5"
    local dir="${__opts_ref[dir]}" tag='' name='' id='' type='' commit=''
    local inner_subtree=''
    local -A split_commits=()
    local -a kept_tags=()
    gst.tags.map_main_to_split_commits "$1" "$2" "$3" split_commits
    for tag in "${__tags_ref[@]}"; do
        read -r name id type commit <<<"$tag"
        gst.push.__find_inner_subtree_of_tag "$dir" "$name" inner_subtree
        [[ -z "$inner_subtree" ]] || {
            gst.wrn "skipping tag '$4$name', which is of '$inner_subtree'"
            continue
        }
        [[ -n "${split_commits[$commit]}" ]] || {
            gst.wrn "skipping tag '$4$name': its commit has no '$dir'," \
                "or is of the subtree's own history"
            continue
        }
        kept_tags+=("$name $id $type ${split_commits[$commit]}")
    done
    __tags_ref=("${kept_tags[@]}")
}

# Find the subtree inside this subtree that a tag belongs to. For example, the
# tag a/b/v1 can be v1 of the subtree a/b, or b/v1 of the subtree a.
# $1: directory of this subtree
# $2: name of the tag, without the prefix
# $3: name of the result variable holding the directory of the inner subtree,
#     empty if there is none
gst.push.__find_inner_subtree_of_tag() {
    local -n __res_ref="$3"
    __res_ref=''
    local rest_of_name="$2" directory="$1" commit=''
    while [[ "$rest_of_name" == */* ]]; do
        directory+="/${rest_of_name%%/*}"
        rest_of_name="${rest_of_name#*/}"
        commit=$(git log -1 --format=%H \
            --grep="^git-subtree-dir: $directory/*\$") || exit
        [[ -z "$commit" ]] || __res_ref="$directory"
    done
}

# Find the tags that the subtree repository lacks. Stop if that repository has
# one of the tags on another commit.
# $1: subtree repository
# $2: name of the array of tags from gst.push.__find_split_of_tags
# $3: name of the result array holding the missing tags
gst.push.__find_new_tags() {
    local -n __tags_ref="$2" __res_ref="$3"
    __res_ref=()
    local push_url='' tag='' name='' split_commit='' remote_commit=''
    local -A remote_tags=()
    local -a moved=()
    # A remote can have another URL for pushes
    push_url=$(git remote get-url --push "$1" 2>/dev/null) || push_url="$1"
    gst.tags.list_remote "$push_url" remote_tags
    for tag in "${__tags_ref[@]}"; do
        read -r name _ _ split_commit <<<"$tag"
        remote_commit="${remote_tags["commit:$name"]}"
        [[ -n "$remote_commit" ]] || __res_ref+=("$tag")
        [[ -z "$remote_commit" || "$remote_commit" == "$split_commit" ]] ||
            moved+=("$name")
    done
    [[ ${#moved[@]} -eq 0 ]] || gst.crt "nothing pushed, as '$1' has these" \
        "tags on other commits: ${moved[*]}"
}

# Make a refspec for each tag. For annotated tags, write new tag objects.
# $1: true to sign signed tags again, else false
# $2: prefix of the tags, for messages
# $3: name of the result array to add the refspecs to
# ${@:4}: tags from gst.push.__find_new_tags
gst.push.__translate_tags() {
    local -n __res_ref="$3"
    local tag='' name='' id='' type='' split_commit='' new_id=''
    local -A tag_object=()
    local -a refused=()
    for tag in "${@:4}"; do
        read -r name id type split_commit <<<"$tag"
        [[ "$type" == tag ]] || {
            __res_ref+=("$split_commit:refs/tags/$name")
            continue
        }
        gst.tags.read_object "$id" tag_object
        [[ ${#tag_object[@]} -ne 0 ]] || {
            gst.wrn "skipping tag '$2$name', which is a tag of a tag"
            continue
        }
        ! "${tag_object[signed]}" || "$1" || {
            refused+=("$2$name")
            continue
        }
        "${tag_object[signed]}" || gst.tags.write_object tag_object \
            "$split_commit" "$name" new_id
        ! "${tag_object[signed]}" || gst.push.__write_signed_tag_object \
            tag_object "$split_commit" "$name" new_id
        __res_ref+=("$new_id:refs/tags/$name")
    done
    [[ ${#refused[@]} -eq 0 ]] || gst.crt "nothing pushed, as these tags" \
        "are signed, and the signatures don't fit the split commits:" \
        "${refused[*]}"$'\n'"hint: use --sign-tags to sign them again."
}

# Write a signed copy of an annotated tag, like gst.tags.write_object. The
# user becomes the tagger, and the date stays the same.
#
# Only `git tag` can sign, but always creates a ref too. A tag of that name can
# exist here. So run `git tag` in an empty temporary repository that shares the
# objects of this one.
# $1: name of the dict from gst.tags.read_object
# $2: commit
# $3: name of the tag
# $4: name of the result variable holding the id of the new tag object
gst.push.__write_signed_tag_object() {
    local -n __tag_ref="$1" __res_ref="$4"
    local temp_dir='' objects_dir='' object_format='' date=''
    gst.util.get_temp_dir temp_dir
    gst.git.get_objects_dir objects_dir
    object_format=$(git rev-parse --show-object-format) || exit
    printf '%s' "${__tag_ref[message]}" >"$temp_dir/tag-message" || exit
    # The header ends with `<seconds> <time zone>`
    date="${__tag_ref[header]##*> }"
    date="${date%$'\n'}"
    # Without such settings, git config fails. That is fine.
    git config -z --get-regexp '^(user|committer|gpg)\.' \
        >"$temp_dir/signing-settings"
    __res_ref=$(
        gst.push.__export_git_settings <"$temp_dir/signing-settings"
        [[ -z "$date" ]] || export GIT_COMMITTER_DATE="@$date"
        git init -q --bare --object-format="$object_format" \
            "$temp_dir/tags.git" >&2 || exit
        export GIT_DIR="$temp_dir/tags.git"
        export GIT_OBJECT_DIRECTORY="$objects_dir"
        git tag -f -s --cleanup=verbatim -F "$temp_dir/tag-message" \
            -- "$3" "$2" >&2 || exit
        git rev-parse "refs/tags/$3"
    ) || gst.crt "can't sign tag '$3'"
}

# Export git settings as variables, which git reads in any repository.
# stdin: output of `git config -z`: `<name>\n<value>\0` for each setting
gst.push.__export_git_settings() {
    local setting=''
    export GIT_CONFIG_COUNT=0
    while IFS= read -r -d '' setting; do
        [[ "$setting" == *$'\n'* ]] || continue
        export "GIT_CONFIG_KEY_$GIT_CONFIG_COUNT=${setting%%$'\n'*}"
        export "GIT_CONFIG_VALUE_$GIT_CONFIG_COUNT=${setting#*$'\n'}"
        GIT_CONFIG_COUNT=$((GIT_CONFIG_COUNT + 1))
    done
}

# gst.unpack: command unpack ==================================================

# Restore the merged commits of detached commits from the messages.
# $1: name of the options dict. With --stdout, print the pack instead.
# ${@:2}: detached commits, all in the history of HEAD by default
gst.unpack() {
    local -n __opts_ref="$1"
    ! "${__opts_ref[stdout]}" || {
        [[ $# -eq 2 ]] || gst.crt "--stdout takes one commit"
        gst.message.print_pack "$2" || gst.crt "can't print the pack of '$2'"
        return
    }
    local -A merged_by=()
    [[ $# -ne 1 ]] || gst.message.find_detached_commits git-subtree-parent \
        "${__opts_ref[dir]}" HEAD merged_by
    [[ $# -eq 1 ]] || gst.message.read_merged_commits merged_by "${@:2}"
    gst.restore.merged_commits merged_by
}

# gst.seal: command seal ======================================================

# Update the pack and the trailers in the message of HEAD after the directory
# was changed on purpose, for example in a rebase. Do nothing for a commit that
# isn't detached. With a split commit, make HEAD carry that commit.
# $1: name of the options dict
# $2 (optional): split commit for HEAD
gst.seal() {
    local -n __opts_ref="$1"
    [[ $# -le 2 ]] || gst.crt "seal takes at most one commit"
    # The trailers of HEAD: merged, carried, tree and dir
    local -A trailers=()
    local dir='' tree='' carried=''
    gst.seal.__read_trailers_of_head trailers
    [[ -n "${trailers[merged]}${trailers[carried]}" || $# -eq 2 ]] || {
        gst.inf "HEAD isn't a detached commit."
        return
    }
    gst.seal.__check_trailers_of_head trailers
    gst.seal.__choose_directory trailers "${__opts_ref[dir]}" "$#" dir
    gst.seal.__get_tree "$dir" "${trailers[merged]}" tree

    carried="${trailers[carried]}"
    [[ $# -eq 1 ]] ||
        gst.seal.__resolve_split_commit "$2" "$dir" "$tree" carried
    [[ "${trailers[tree]}" != "$tree" ||
        "$carried" != "${trailers[carried]}" ]] || {
        gst.inf "HEAD is sealed already."
        return
    }
    # Without a new split commit, change the tree of the old one
    [[ $# -eq 2 || -z "$carried" ]] || {
        gst.carried.unpack HEAD "$carried"
        gst.carried.replace_tree "$carried" "$tree" carried
    }
    gst.seal.__write_message trailers "$dir" "$tree" "$carried"
    gst.seal.__amend_message "${__opts_ref[gpg_sign]}"
    gst.inf "Sealed HEAD with '$dir' at tree $tree."
}

# Read the trailers of git st in the message of HEAD.
# $1: name of the result dict with the keys merged, carried, tree and dir
gst.seal.__read_trailers_of_head() {
    local -n __dic_ref="$1"
    __dic_ref=()
    gst.message.get_trailer HEAD git-subtree-parent "$1[merged]"
    gst.message.get_trailer HEAD git-subtree-commit "$1[carried]"
    gst.message.get_trailer HEAD git-subtree-tree "$1[tree]"
    gst.message.get_trailer HEAD git-subtree-dir "$1[dir]"
}

# Stop if the trailers of HEAD are damaged, or are of several commits.
# $1: name of the dict from gst.seal.__read_trailers_of_head
gst.seal.__check_trailers_of_head() {
    local -n __trailers_ref="$1"
    local merged="${__trailers_ref[merged]}"
    local carried="${__trailers_ref[carried]}"
    [[ "$merged" != *' '* && "$carried" != *' '* &&
        "${__trailers_ref[tree]}" != *' '* ]] ||
        gst.crt "HEAD combines several detached commits"
    [[ -z "$merged" ]] ||
        gst.message.check_trailer_ids git-subtree-parent HEAD "$merged"
    [[ -z "$carried" ]] ||
        gst.message.check_trailer_ids git-subtree-commit HEAD "$carried"
}

# Choose the directory to seal: that of the trailers, or that of --prefix if
# HEAD has no trailers yet. Stop if both differ.
# $1: name of the dict from gst.seal.__read_trailers_of_head
# $2: directory from --prefix, may be empty
# $3: number of arguments of `seal`: 2 with a split commit
# $4: name of the result variable holding the directory
gst.seal.__choose_directory() {
    local -n __trailers_ref="$1" __res_ref="$4"
    local trailer_dir="${__trailers_ref[dir]}"
    [[ -z "${__trailers_ref[merged]}${__trailers_ref[carried]}" ]] || {
        [[ "$3" -eq 1 || -z "$2" || "$2" == "$trailer_dir" ]] ||
            gst.crt "HEAD is a detached commit of '$trailer_dir' already"
        __res_ref="$trailer_dir"
        return
    }
    [[ -n "$2" ]] || gst.crt "you must provide the --prefix option."
    [[ -z "$trailer_dir" ]] ||
        gst.crt "HEAD has trailers for '$trailer_dir' already."
    __res_ref="$2"
}

# Get the tree of the directory in HEAD. The directory may be missing, unless
# HEAD merged a subtree commit.
# $1: directory
# $2: commit that HEAD merged, may be empty
# $3: name of the result variable holding the tree
gst.seal.__get_tree() {
    local -n __res_ref="$3"
    local head_tree=''
    gst.git.get_directory_tree HEAD "$1" head_tree
    [[ -n "$head_tree" || -n "$2" ]] || gst.git.get_empty_tree head_tree
    [[ -n "$head_tree" ]] || gst.crt "'$1' is not in HEAD"
    __res_ref="$head_tree"
}

# Get the split commit that the user gave. Stop if the files differ from the
# directory in HEAD.
# $1: name of the commit
# $2: directory
# $3: tree of the directory in HEAD
# $4: name of the result variable holding the commit
gst.seal.__resolve_split_commit() {
    local -n __res_ref="$4"
    local given_commit='' given_tree=''
    gst.git.resolve_commit "$1" given_commit
    gst.git.get_root_tree "$given_commit" given_tree
    [[ "$given_tree" == "$3" ]] ||
        gst.crt "the files of $1 differ from '$2' in HEAD"
    __res_ref="$given_commit"
}

# Write the message of HEAD with a new pack and new trailers to the temporary
# file sealed-message.
# $1: name of the dict from gst.seal.__read_trailers_of_head
# $2: directory
# $3: tree of the directory in HEAD
# $4: carried split commit, may be empty
gst.seal.__write_message() {
    local -n __trailers_ref="$1"
    local merged="${__trailers_ref[merged]}" temp_dir='' carried_dir=''
    gst.util.get_temp_dir temp_dir
    [[ -z "$merged" ]] || gst.seal.__restore_merged_commit "$merged"
    gst.message.write_parts HEAD "$temp_dir"
    local is_detached=true
    [[ -n "$merged${__trailers_ref[carried]}" ]] || is_detached=false
    ! "$is_detached" || [[ -s "$temp_dir/after" ]] ||
        gst.crt "HEAD carries no pack"
    "$is_detached" || gst.seal.__start_trailers "$2" "$temp_dir"
    # The directory for carried split commits gives access to all objects
    gst.carried.get_objects_dir carried_dir
    (
        export GIT_OBJECT_DIRECTORY="$carried_dir" GIT_NO_REPLACE_OBJECTS=1
        gst.message.write_pack "$temp_dir/pack" "$3" "$merged" "$4"
    ) || exit
    {
        cat -- "$temp_dir/before" "$temp_dir/pack"
        printf '\n'
        gst.seal.__print_renewed_trailers "$merged" "$4" "$3" \
            <"$temp_dir/after"
    } >"$temp_dir/sealed-message" ||
        gst.crt "can't write $temp_dir/sealed-message"
}

# Restore the commit that HEAD merged from the old pack, if the commit is
# missing.
# $1: merged commit
gst.seal.__restore_merged_commit() {
    local -A merged_by
    gst.message.read_merged_commits merged_by HEAD
    gst.restore.merged_commits merged_by
    gst.git.have_all_files "$1" || gst.crt "objects of $1 are missing; fetch" \
        "it from the subtree repository"
}

# Give a message without trailers a paragraph for trailers.
# $1: directory of the subtree
# $2: directory with the files of gst.message.write_parts
gst.seal.__start_trailers() {
    local text=''
    text="$(<"$2/before")"
    printf '%s\n\n' "$text" >"$2/before" || exit
    printf 'git-subtree-dir: %s\n' "$1" >"$2/after" || exit
}

# Replace the trailers of a detached commit. Other lines stay.
# $1: merged commit, may be empty
# $2: carried split commit, may be empty
# $3: tree of the directory
# stdin: part of the message after the pack
gst.seal.__print_renewed_trailers() {
    local line=''
    while IFS= read -r line; do
        [[ ! "$line" =~ ^git-subtree-(parent|commit|tree): ]] || continue
        printf '%s\n' "$line"
        [[ "$line" == git-subtree-dir:* ]] || continue
        [[ -z "$1" ]] || printf '%s\n' "git-subtree-parent: $1"
        [[ -z "$2" ]] || printf '%s\n' "git-subtree-commit: $2"
        printf '%s\n' "git-subtree-tree: $3"
    done
}

# Replace the message of HEAD with the temporary file sealed-message. The
# index, the files and the author stay.
# $1: option to sign the commit, may be empty
gst.seal.__amend_message() {
    local temp_dir=''
    local -a options=(--amend --only --allow-empty --no-verify)
    gst.util.get_temp_dir temp_dir
    [[ -z "$1" ]] || options+=("$1")
    git commit -q "${options[@]}" --cleanup=verbatim \
        -F "$temp_dir/sealed-message" || exit
}

# gst.drop_cache: command drop-cache ==========================================

# Remove the caches of one subtree, or of all subtrees without --prefix.
# $1: name of the options dict
gst.drop_cache() {
    local -n __opts_ref="$1"
    [[ $# -eq 1 ]] || gst.crt "drop-cache takes no arguments"
    local dir="${__opts_ref[dir]}" caches_root='' cache=''
    local -a caches=()
    gst.cache.get_root caches_root
    [[ -z "$dir" ]] ||
        gst.drop_cache.__find_caches_of "$dir" "$caches_root" caches
    [[ -n "$dir" ]] || gst.drop_cache.__find_all_caches caches
    for cache in "${caches[@]}"; do
        gst.cache.remove "$caches_root/$cache"
        gst.inf "Dropped cache $cache"
    done
    # Remove also caches without a ref
    [[ -n "$dir" ]] || rm -rf -- "${caches_root:?}" ||
        gst.crt "can't remove $caches_root"
}

# Find the caches of one subtree. Caches of old versions don't name the
# subtree. Take these too: the next split only takes longer.
# $1: directory of the subtree
# $2: directory of all caches
# $3: name of the result array holding the names of the caches
gst.drop_cache.__find_caches_of() {
    local -n __res_ref="$3"
    __res_ref=()
    local cache_dir='' cached_subtree=''
    for cache_dir in "$2"/*/; do
        cache_dir="${cache_dir%/}"
        [[ -d "$cache_dir" ]] || continue
        cached_subtree="$1"
        [[ ! -f "$cache_dir/prefix" ]] ||
            cached_subtree="$(<"$cache_dir/prefix")"
        [[ "$cached_subtree" != "$1" ]] || __res_ref+=("${cache_dir##*/}")
    done
}

# Find the caches of all subtrees by the refs.
# $1: name of the result array holding the names of the caches
gst.drop_cache.__find_all_caches() {
    local -n __res_ref="$1"
    __res_ref=()
    local ref=''
    while read -r ref; do
        __res_ref+=("${ref#refs/subtree-cache/}")
    done < <(git for-each-ref --format='%(refname)' refs/subtree-cache)
    wait "$!" || exit
}

# gst.version: command version ================================================

# Print the version of this script.
# $@: arguments, must be empty
gst.version() {
    [[ $# -eq 0 ]] || gst.crt "version takes no arguments"
    local version=''
    gst.version.get version
    printf 'git st version %s\n' "$version"
}

# Get the version: `<major>.<minor>`. The major version is part of the name of
# each cache. Raise the major version when the same options give other split
# commits, or when the files of a cache change.
# $1: name of the result variable holding the version
gst.version.get() {
    local -n __res_ref="$1"
    __res_ref=0.1
}

# Main ========================================================================

# Read the options and run the command.
# $@: arguments of `git st`
gst.main() {
    log_quiet=false log_debug=false indent=0
    gst.__check_installation
    local -a args=()
    gst.args.normalize args "$@"
    local -A opts=()
    gst.args.parse opts "${args[@]}"
    local -a command_args=("${args[@]:opts[arguments_start]}")
    # Show the version outside of a repository too
    [[ "${opts[command]}" != version ]] || {
        gst.version "${command_args[@]}"
        return
    }

    # shellcheck source=/dev/null
    source git-sh-setup
    require_work_tree
    log_quiet="${opts[quiet]}"
    log_debug="${opts[debug]}"
    gst.args.check_prefix "${opts[command]}" "${opts[prefix]}"
    gst.args.check_combinations opts
    gst.args.clean_prefix "${opts[prefix]}" "opts[dir]"

    gst.dbg "command: {${opts[command]}}"
    gst.dbg "quiet: {${opts[quiet]}}"
    gst.dbg "dir: {${opts[dir]}}"
    gst.dbg "opts: {${command_args[*]}}"
    gst.dbg "gpg-sign: {${opts[gpg_sign]}}"
    gst.dbg

    # Remove the temporary files of all commands at the end
    trap 'rm -rf -- "${GIT_DIR:?}/subtree-tmp.$$"' EXIT
    "gst.${opts[command]//-/_}" opts "${command_args[@]}"
}

gst.main "$@"
