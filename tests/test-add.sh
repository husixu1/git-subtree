#!/bin/bash
# Test git subtree add, and the help: ported from git's t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Shows short help text for -h, ending like git's parseopt does for it: with
# 129 up to git 2.54, with 0 since
test_shows_short_help_text_for_h() {
    local test_count=1 code=0
    printf 'x\n--\n' | git rev-parse --parseopt -- -h >/dev/null || code=$?
    __test.expect_code "$code" git subtree -h >out 2>err || fail
    __test.must_be_empty err || fail
    grep -e "^ *or: git subtree pull" out || fail
    grep -F -e "--[no-]annotate" out || fail
} >&"$_OUT" 2>&1

# No merge from non-existent subtree
test_no_merge_from_non_existent_subtree() {
    local test_count=2
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        __test.must_fail git subtree merge --prefix="sub dir" \
            FETCH_HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# No pull from non-existent subtree
test_no_pull_from_non_existent_subtree() {
    local test_count=3
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        __test.must_fail git subtree pull --prefix="sub dir" ./"sub proj" \
            HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add rejects flags for split
test_add_rejects_flags_for_split() {
    local test_count=4
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        __test.wrong_flag git subtree add --prefix="sub dir" --annotate=foo \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree add --prefix="sub dir" --branch=foo \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree add --prefix="sub dir" --ignore-joins \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree add --prefix="sub dir" --onto=foo \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree add --prefix="sub dir" --rejoin \
            FETCH_HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add subproj as subtree into sub dir/ with --prefix
test_add_subproj_as_subtree_into_sub_dir_with_prefix() {
    local test_count=5
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Add 'sub dir/' from commit '$(git rev-parse FETCH_HEAD)'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add subproj as subtree into sub dir/ with --prefix and --message
test_add_subproj_as_subtree_into_sub_dir_with_prefix_and_message() {
    local test_count=6
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" --message="Added subproject" \
            FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = "Added subproject" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add subproj as subtree into sub dir/ with --prefix as -P and --message as -m
test_add_subproj_as_subtree_into_sub_dir_with_prefix_as_p_and_mes() {
    local test_count=7
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add -P "sub dir" -m "Added subproject" FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = "Added subproject" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add subproj as subtree into sub dir/ with --squash and --prefix and
# --message
test_add_subproj_as_subtree_into_sub_dir_with_squash_and_prefix_a() {
    local test_count=8
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" \
            --message="Added subproject with squash" --squash \
            FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Added subproject with squash" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Take a prefix given as ./<dir> as <dir>, for git and the trailers
test_add_dot_slash_prefix() {
    __test.create_repo sub || fail
    __test.create_commit sub sub1 || fail
    __test.create_commit . main1 || fail
    assert "git subtree add --prefix=./lib/./a ./sub HEAD"
    assert "git cat-file -e HEAD:lib/a/sub1"
    assert "git log -1 --format=%B | grep -qx 'git-subtree-dir: lib/a'"
    assert "git subtree split --prefix=./lib/a"
} >&"$_OUT" 2>&1
