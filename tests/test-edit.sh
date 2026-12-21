#!/bin/bash
# Test editing the commit messages of add, merge and pull.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit

source prelude.sh

# Create a repository main, and sub with two commits. Set EDITOR to a script
# that saves the message it gets as `seen` and puts in the file `new`.
setup() {
    rm -rf "${TEST_DIR:?}/work"
    mkdir -p "$TEST_DIR/work" || exit 1
    cd "$TEST_DIR/work" || exit 1
    unset test_tick GIT_COMMITTER_DATE GIT_AUTHOR_DATE
    __test.create_repo main || exit 1
    __test.create_repo sub || exit 1
    __test.create_commit main main1 >/dev/null || exit 1
    __test.create_commit sub sub1 >/dev/null || exit 1
    printf '%s\n' '#!/bin/bash' "cp \"\$1\" '$PWD/seen'" \
        "cat '$PWD/new' >\"\$1\"" >editor || exit 1
    chmod +x editor || exit 1
    export EDITOR="$PWD/editor"
    printf '%s\n' 'My subject' '' 'My body' '# a comment' >new || exit 1
    cd main || exit 1
}

# Print the message of the last commit without a pack.
__test.message() {
    git log -1 --format=%B | sed '/^-----BEGIN/,/^-----END/d'
}

# Add the trailers after the message that the user writes
test_edit_add() {
    local head='' s1=''
    head="$(git rev-parse HEAD)" || fail
    s1="$(git -C ../sub rev-parse HEAD)" || fail
    git subtree add --edit --prefix=lib ../sub HEAD || fail
    assert_equals "Add 'lib/' from commit '$s1'" "$(head -1 ../seen)"
    assert_fails "grep -v '^#' ../seen | grep git-subtree-"
    assert_equals "$(printf '%s\n' 'My subject' '' 'My body' '' \
        'git-subtree-dir: lib' "git-subtree-mainline: $head" \
        "git-subtree-split: $s1")" "$(__test.message)"
    assert "git subtree split --prefix=lib"
} >&"$_OUT" 2>&1

# Edit the messages of squashed adds, which take no trailers
test_edit_add_squash() {
    git subtree add --edit --squash --prefix=lib ../sub HEAD || fail
    assert "grep -q \"^Merge commit '.*' as 'lib'\" ../seen"
    assert_equals "$(printf '%s\n' 'My subject' '' 'My body')" \
        "$(__test.message)"
} >&"$_OUT" 2>&1

# Edit the messages of detached commits without their pack
test_edit_detached() {
    local s2=''
    git subtree add --edit --detached --prefix=lib ../sub HEAD || fail
    assert_fails "grep -q 'BEGIN GIT\|^git-subtree' ../seen"
    assert_equals 'My subject' "$(__test.last_commit_subject)"
    __test.create_commit . lib/local || fail
    __test.create_commit ../sub sub2 || fail
    s2="$(git -C ../sub rev-parse HEAD)" || fail
    git subtree pull --edit --detached --prefix=lib ../sub HEAD || fail
    assert "grep -q \"^Merge 'lib/' from commit '$s2'\" ../seen"
    assert_fails "grep -q 'BEGIN GIT\|^git-subtree' ../seen"
    assert_equals 'My subject' "$(__test.last_commit_subject)"
    assert_equals "$s2" "$(git rev-parse \
        "$(git subtree split --prefix=lib)^2")"
} >&"$_OUT" 2>&1

# Let git merge open the editor for merges
test_edit_merge() {
    git subtree add --no-edit --prefix=lib ../sub HEAD || fail
    assert_fails "test -e ../seen"
    __test.create_commit ../sub sub2 || fail
    git subtree pull --edit --prefix=lib ../sub HEAD || fail
    assert "grep -q '^Merge' ../seen"
    assert_equals 'My subject' "$(__test.last_commit_subject)"
} >&"$_OUT" 2>&1

# Change nothing when the message is left empty or the editor fails
test_edit_abort() {
    local head='' type='' editor="$EDITOR"
    git subtree add --no-edit --detached --prefix=old ../sub HEAD || fail
    __test.create_commit ../sub sub2 || fail
    head="$(git rev-parse HEAD)" || fail
    echo '# only a comment' >../new || fail
    for EDITOR in "$editor" false; do
        for type in --no-detached --detached; do
            assert_fails "git subtree add -e $type -P lib ../sub HEAD"
        done
        assert_fails "git subtree pull -e --detached -P old ../sub HEAD"
        assert_equals "$head" "$(git rev-parse HEAD)"
        assert_equals "" "$(git status --short)"
    done
} >&"$_OUT" 2>&1

# Open the editor by default like git merge, but not with --message
test_edit_default() {
    export GIT_MERGE_AUTOEDIT=yes
    git subtree add --prefix=one --message=given ../sub HEAD || fail
    assert_fails "test -e ../seen"
    assert_equals given "$(__test.last_commit_subject)"
    git subtree add --edit --prefix=two --message=given ../sub HEAD || fail
    assert_equals given "$(head -1 ../seen)"
    rm ../seen || fail
    git subtree add --no-edit --prefix=three ../sub HEAD || fail
    assert_fails "test -e ../seen"
    git subtree add --prefix=four ../sub HEAD || fail
    assert "test -e ../seen"
    rm ../seen || fail
    # Leave the messages of rejoins alone: they carry trailers
    git subtree split --prefix=four --rejoin || fail
    assert_fails "test -e ../seen"
    assert "__test.wrong_flag git subtree split --prefix=four --edit"
    export GIT_MERGE_AUTOEDIT=no
} >&"$_OUT" 2>&1

# Stop a split when git can't list the history, instead of splitting a part
test_split_stops_on_bad_onto() {
    git subtree add --prefix=lib ../sub HEAD || fail
    assert_fails "git subtree split --prefix=lib --onto=missing"
} >&"$_OUT" 2>&1
