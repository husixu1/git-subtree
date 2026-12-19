#!/bin/bash
# Test git subtree merge: ported from git's t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Merge rejects flags for split
test_merge_rejects_flags_for_split() {
    local test_count=9
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        __test.wrong_flag git subtree merge --prefix="sub dir" --annotate=foo \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree merge --prefix="sub dir" --branch=foo \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree merge --prefix="sub dir" --ignore-joins \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree merge --prefix="sub dir" --onto=foo \
            FETCH_HEAD || exit 1
        __test.wrong_flag git subtree merge --prefix="sub dir" --rejoin \
            FETCH_HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge new subproj history into sub dir/ with --prefix
test_merge_new_subproj_history_into_sub_dir_with_prefix() {
    local test_count=10
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Merge commit '$(git rev-parse FETCH_HEAD)'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge new subproj history into sub dir/ with --prefix and --message
test_merge_new_subproj_history_into_sub_dir_with_prefix_and_messa() {
    local test_count=11
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" \
            --message="Merged changes from subproject" FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Merged changes from subproject" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge new subproj history into sub dir/ with --squash and --prefix and
# --message
test_merge_new_subproj_history_into_sub_dir_with_squash_and_prefi() {
    local test_count=12
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_repo "$test_count" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" \
            --message="Merged changes from subproject using squash" --squash \
            FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Merged changes from subproject using squash" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge the added subproj again, should do nothing
test_merge_the_added_subproj_again_should_do_nothing() {
    local test_count=13
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
        # this shouldn not actually do anything, since FETCH_HEAD
        # is already a parent
        result=$(git merge -s ours -m "merge -s -ours" FETCH_HEAD) || exit 1
        test "${result}" = "Already up to date." || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge new subproj history into subdir/ with a slash appended to the argument
# of --prefix
test_merge_new_subproj_history_into_subdir_with_a_slash_appended() {
    local test_count=14
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/subproj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/subproj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./subproj HEAD || exit 1
        git subtree add --prefix=subdir/ FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/subproj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./subproj HEAD || exit 1
        git subtree merge --prefix=subdir/ FETCH_HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Merge commit '$(git rev-parse FETCH_HEAD)'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge with --squash after annotated tag was added/merged with --squash
# pre-v2.32.0
test_merge_with_squash_after_annotated_tag_was_added_merged_with() {
    local test_count=15
    __test.create_pre2_32_repo "$test_count" || fail
    git -C "$test_count-clone" fetch "../$test_count-sub" sub2 || fail
    __test.must_fail git -C "$test_count-clone" subtree merge --prefix="sub" \
        --squash FETCH_HEAD || fail
    git -C "$test_count-clone" subtree merge --prefix="sub" --squash \
        FETCH_HEAD "../$test_count-sub" || fail
} >&"$_OUT" 2>&1
