#!/bin/bash
# Test git subtree pull: ported from git's t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Pull requires option --prefix
test_pull_requires_option_prefix() {
    local test_count=34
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
        __test.must_fail git subtree pull ./"sub proj" HEAD >out 2>err || exit 1

        echo "fatal: you must provide the --prefix option." >expected || exit 1
        __test.must_be_empty out || exit 1
        __test.cmp expected err || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Pull requires path given by option --prefix must exist
test_pull_requires_path_given_by_option_prefix_must_exist() {
    local test_count=35
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        __test.must_fail git subtree pull --prefix="sub dir" ./"sub proj" HEAD \
            >out 2>err || exit 1

        echo "fatal: 'sub dir' does not exist; use 'git subtree add'" \
            >expected || exit 1
        __test.must_be_empty out || exit 1
        __test.cmp expected err || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Pull basic operation
test_pull_basic_operation() {
    local test_count=36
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
        exp=$(git -C "sub proj" rev-parse --verify HEAD:) || exit 1
        git subtree pull --prefix="sub dir" ./"sub proj" HEAD || exit 1
        act=$(git rev-parse --verify HEAD:"sub dir") || exit 1
        test "$act" = "$exp" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Pull rejects flags for split
test_pull_rejects_flags_for_split() {
    local test_count=37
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
        __test.must_fail git subtree pull --prefix="sub dir" --annotate=foo \
            ./"sub proj" HEAD || exit 1
        __test.must_fail git subtree pull --prefix="sub dir" --branch=foo \
            ./"sub proj" HEAD || exit 1
        __test.must_fail git subtree pull --prefix="sub dir" --ignore-joins \
            ./"sub proj" HEAD || exit 1
        __test.must_fail git subtree pull --prefix="sub dir" --onto=foo \
            ./"sub proj" HEAD || exit 1
        __test.must_fail git subtree pull --prefix="sub dir" --rejoin \
            ./"sub proj" HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Pull with --squash after annotated tag was added/merged with --squash
# pre-v2.32.0
test_pull_with_squash_after_annotated_tag_was_added_merged_with_s() {
    local test_count=38
    __test.create_pre2_32_repo "$test_count" || fail
    git -C "$test_count-clone" subtree -d pull --prefix="sub" --squash \
        "../$test_count-sub" sub2 || fail
} >&"$_OUT" 2>&1
