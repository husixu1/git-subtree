#!/bin/bash
# Set up what the tests of git-st share: the environment of git's own
# test suite (contrib/subtree/t/t7900-subtree.sh), from which these tests
# are ported, and its helpers. bash_unit sources each test file in its own
# subshell, from the file's directory, then calls `setup_suite`.
# shellcheck disable=SC2034 # variables used by the test files

# Make a sandbox with its own HOME and git configuration, like git's
# test-lib.sh: fixed names and dates, and no settings of the user. Let git
# run the script under test as `git st`, from an exec path of its own.
__test.setup_sandbox() {
    # Show the output of the tests with `DEBUG=1 bash_unit ...`
    local output=/dev/null
    [[ -z "$DEBUG" ]] || output=/dev/stderr
    exec {_OUT}<>"$output"
    # Find the root of the repository: bash_unit runs from tests/
    ROOT="${PWD%/tests}"
    TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/actions-test.XXXXXXXXXX")"
    mkdir -p "$TEST_DIR"/{home,exec,work}

    local name=''
    for name in "${!GIT_@}" "${!XDG_@}"; do
        unset "$name"
    done
    export HOME="$TEST_DIR/home" GIT_CONFIG_NOSYSTEM=1 TZ=UTC LC_ALL=C \
        LANG=C EDITOR=: PAGER=cat GIT_MERGE_AUTOEDIT=no
    export GIT_AUTHOR_NAME='A U Thor' GIT_AUTHOR_EMAIL=author@example.com
    export GIT_COMMITTER_NAME='C O Mitter'
    export GIT_COMMITTER_EMAIL=committer@example.com
    git config --global init.defaultBranch main
    git config --global protocol.file.allow always
    __test.make_exec_path
}

# Remove the sandbox when all tests of the file are done
teardown_suite() { rm -rf "${TEST_DIR:?}"; }

# Make an exec path of git with the script under test as git-st, and
# links to all else of the installed one.
__test.make_exec_path() {
    local installed=''
    installed="$(git --exec-path)" || return 1
    cp -s -- "$installed"/* "$TEST_DIR/exec/" 2>/dev/null
    # Remove git's own version, so that no test runs it by mistake
    rm -f -- "${TEST_DIR:?}/exec/git-subtree"
    cp "$ROOT/git-st.sh" "$TEST_DIR/exec/git-st" || return 1
    chmod +x "$TEST_DIR/exec/git-st"
    export GIT_EXEC_PATH="$TEST_DIR/exec"
}

# Set up the sandbox, unless a test file needs more
setup_suite() { __test.setup_sandbox; }

# Start each test in an empty repository, like the trash directory of git's
# tests, with their dates.
setup() {
    rm -rf "${TEST_DIR:?}/work"
    git init -q "$TEST_DIR/work" || exit 1
    cd "$TEST_DIR/work" || exit 1
    unset test_tick GIT_COMMITTER_DATE GIT_AUTHOR_DATE
}

# GIT'S TEST-LIB =============================================================

# Move the dates of the next commits on by a minute.
__test.tick() {
    test_tick=$((${test_tick:-1112911933} + 60))
    export GIT_COMMITTER_DATE="$test_tick -0700"
    export GIT_AUTHOR_DATE="$test_tick -0700"
}

# Commit a file whose name and content derive from a message, and tag it,
# like `test_commit` of git's tests.
# $@: [-C <dir>] [--annotate] [--no-tag] <message> [<file> [<content>
#     [<tag>]]]
__test.commit() {
    local dir='.' tag=light
    while [[ $# -gt 0 ]]; do
        case "$1" in
        -C)
            dir="$2"
            shift
            ;;
        --annotate) tag=annotate ;;
        --no-tag) tag=none ;;
        *) break ;;
        esac
        shift
    done
    local file="${2:-$1.t}"
    printf '%s\n' "${3-$1}" >|"$dir/$file" || return 1
    git -C "$dir" add -- "$file" || return 1
    __test.tick
    git -C "$dir" commit -m "$1" || return 1
    case "$tag" in
    light) git -C "$dir" tag "${4:-$1}" ;;
    annotate)
        __test.tick
        git -C "$dir" tag -a -m "$1" "${4:-$1}"
        ;;
    esac
}

# Fail unless a command fails on its own, not by a signal or a missing
# command, like `test_must_fail` of git's tests.
# $@: command
__test.must_fail() {
    local status=0
    "$@" || status=$?
    ((status != 0)) || {
        printf 'test_must_fail: command succeeded: %s\n' "$*" >&2
        return 1
    }
    ((status <= 128 && status != 126 && status != 127)) || {
        printf 'test_must_fail: died with %s: %s\n' "$status" "$*" >&2
        return 1
    }
}

# Check the exit status of a command.
# $1: expected status
# ${@:2}: command
__test.expect_code() {
    local status=0
    "${@:2}" || status=$?
    ((status == $1))
}

# Check that a file is empty.
# $1: file
__test.must_be_empty() { [[ -f "$1" && ! -s "$1" ]]; }

# Compare two files, and show how they differ.
# $1: expected
# $2: actual
__test.cmp() { diff -u -- "$1" "$2"; }

# Check that a file exists.
# $1: file
__test.path_is_file() { [[ -f "$1" ]]; }

# Print each argument on a line of its own.
# $@: lines
__test.write_lines() { printf '%s\n' "$@"; }

# Compare the number of lines of a file with a number.
# $1: operator of `test`, e.g. = or -le
# $2: number
# $3: file
__test.line_count() {
    local count=0
    count="$(wc -l <"$3")" || return 1
    test "$((count))" "$1" "$2"
}

# SUBTREE TESTS ===============================================================

# Create a repository whose `git log` shows relative dates: git subtree
# parses that output and must not depend on such settings.
# $1: directory
__test.create_repo() {
    git init -q "$1" || return 1
    git -C "$1" config log.date relative
}

# Commit a file in a repository, named and filled after the commit.
# $1: repository
# $2: file, also the message
__test.create_commit() (
    cd "$1" || exit 1
    mkdir -p "$(dirname "$2")" || exit 1
    printf '%s\n' "$2" >|"$2" || exit 1
    git add "$2" || exit 1
    git commit -m "$2"
)

# Check that a command stops on a flag of another command.
# $@: command
__test.wrong_flag() {
    __test.must_fail "$@" >out 2>err || return 1
    __test.must_be_empty out || return 1
    grep "flag does not make sense with" err
}

# Print the subject of the last commit.
__test.last_commit_subject() { git log --pretty=format:%s -1; }

# Create a subtree added with --squash of an annotated tag the way
# git subtree did before 2.32.0: its trailer names the tag, not the commit.
# Create the repositories <name>, <name>-sub, added as sub, and <name>-clone,
# which has the old trailer through a replace ref.
# $1: name
__test.create_pre2_32_repo() {
    local tag='' commit='' new_commit=''
    __test.create_repo "$1" || return 1
    __test.create_repo "$1-sub" || return 1
    __test.commit -C "$1" main1 || return 1
    __test.commit -C "$1-sub" --annotate sub1 || return 1
    git -C "$1" st add --prefix="sub" --squash "../$1-sub" sub1 ||
        return 1
    tag=$(git -C "$1" rev-parse FETCH_HEAD) || return 1
    commit=$(git -C "$1" rev-parse 'FETCH_HEAD^{commit}') || return 1
    git -C "$1" log -1 --format=%B 'HEAD^2' >msg || return 1
    __test.commit -C "$1-sub" --annotate sub2 || return 1
    git clone --no-local "$1" "$1-clone" || return 1
    new_commit=$(sed -e "s/$commit/$tag/" msg |
        git -C "$1-clone" commit-tree 'HEAD^2^{tree}') || return 1
    git -C "$1-clone" replace 'HEAD^2' "$new_commit"
}

# Create a subtree with one commit on an orphan branch, and add it to the
# current branch. The commit has the subject and tag <file> and the file
# <file>.t.
# $1: repository
# $2: orphan branch
# $3: prefix
# $4: file
# ${@:5}: further arguments of `subtree add`
__test.create_subtree_add() (
    local last=''
    cd "$1" || exit 1
    last="$(git branch --show-current)" || exit 1
    git switch --orphan "$2" || exit 1
    __test.commit "$4" || exit 1
    git checkout "$last" || exit 1
    git st add --prefix="$3" "${@:5}" "$2"
)
