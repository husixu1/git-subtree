#!/bin/bash
# Test git subtree push: ported from git's t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Push requires option --prefix
test_push_requires_option_prefix() {
    local test_count=39
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
        echo "fatal: you must provide the --prefix option." >expected || exit 1
        __test.must_fail git subtree push "./sub proj" from-mainline >actual \
            2>&1 || exit 1
        __test.cmp expected actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push requires path given by option --prefix must exist
test_push_requires_path_given_by_option_prefix_must_exist() {
    local test_count=40
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
        expected="fatal: 'non-existent-directory' does not exist;"
        expected+=" use 'git subtree add'"
        echo "$expected" >expected || exit 1
        __test.must_fail git subtree push --prefix=non-existent-directory \
            "./sub proj" from-mainline >actual 2>&1 || exit 1
        __test.cmp expected actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push rejects flags for add
test_push_rejects_flags_for_add() {
    local test_count=41
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        __test.wrong_flag git subtree split --prefix="sub dir" --squash \
            ./"sub proj" from-mainline || exit 1
        __test.wrong_flag git subtree split --prefix="sub dir" --message=foo \
            ./"sub proj" from-mainline || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push basic operation
test_push_basic_operation() {
    local test_count=42
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        before=$(git rev-parse --verify HEAD) || exit 1
        split_hash=$(git subtree split --prefix="sub dir") || exit 1
        git subtree push --prefix="sub dir" ./"sub proj" from-mainline || exit 1
        test "$before" = "$(git rev-parse --verify HEAD)" || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push sub dir/ with --rejoin
test_push_sub_dir_with_rejoin() {
    local test_count=43
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        split_hash=$(git subtree split --prefix="sub dir" \
            --annotate="*") || exit 1
        git subtree push --prefix="sub dir" --annotate="*" --rejoin \
            ./"sub proj" from-mainline || exit 1
        test "$(__test.last_commit_subject)" = \
            "Split 'sub dir/' into commit '$split_hash'" || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push sub dir/ with --rejoin from scratch
test_push_sub_dir_with_rejoin_from_scratch() {
    local test_count=44
    __test.create_repo "$test_count" || fail
    __test.create_commit "$test_count" main1 || fail
    (
        cd "$test_count" || exit 1
        mkdir "sub dir" || exit 1
        echo file >"sub dir"/file || exit 1
        git add "sub dir/file" || exit 1
        git commit -m"sub dir file" || exit 1
        split_hash=$(git subtree split --prefix="sub dir" --rejoin) || exit 1
        git init --bare "sub proj.git" || exit 1
        git subtree push --prefix="sub dir" --rejoin ./"sub proj.git" \
            from-mainline || exit 1
        test "$(__test.last_commit_subject)" = \
            "Split 'sub dir/' into commit '$split_hash'" || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj.git" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push sub dir/ with --rejoin and --message
test_push_sub_dir_with_rejoin_and_message() {
    local test_count=45
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        git subtree push --prefix="sub dir" --message="Split & rejoin" \
            --annotate="*" --rejoin ./"sub proj" from-mainline || exit 1
        test "$(__test.last_commit_subject)" = "Split & rejoin" || exit 1
        split_hash="$(git rev-parse --verify HEAD^2)" || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push "sub dir"/ with --rejoin and --squash
test_push_sub_dir_with_rejoin_and_squash() {
    local test_count=46
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" --squash FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git subtree pull --prefix="sub dir" --squash ./"sub proj" HEAD || exit 1
        MAIN=$(git rev-parse --verify HEAD) || exit 1
        SUB=$(git -C "sub proj" rev-parse --verify HEAD) || exit 1

        SPLIT=$(git subtree split --prefix="sub dir" --annotate="*") || exit 1
        git subtree push --prefix="sub dir" --annotate="*" --rejoin --squash \
            ./"sub proj" from-mainline || exit 1

        __test.must_fail git merge-base --is-ancestor "$SUB" HEAD || exit 1
        __test.must_fail git merge-base --is-ancestor "$SPLIT" HEAD || exit 1
        git rev-list HEAD "^$MAIN" >commit-list || exit 1
        __test.line_count "=" 2 commit-list || exit 1
        test "$(git rev-parse --verify HEAD:)" = \
            "$(git rev-parse --verify "$MAIN:")" || exit 1
        test "$(git rev-parse --verify HEAD:"sub dir")" = \
            "$(git rev-parse --verify "$SPLIT:")" || exit 1
        test "$(git rev-parse --verify HEAD^1)" = "$MAIN" || exit 1
        test "$(git rev-parse --verify HEAD^2)" != "$SPLIT" || exit 1
        test "$(git rev-parse --verify HEAD^2:)" = \
            "$(git rev-parse --verify "$SPLIT:")" || exit 1
        test "$(__test.last_commit_subject)" = \
            "Split 'sub dir/' into commit '$SPLIT'" || exit 1
        test "$SPLIT" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push "sub dir"/ with --branch
test_push_sub_dir_with_branch() {
    local test_count=47
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        split_hash=$(git subtree split --prefix="sub dir" \
            --annotate="*") || exit 1
        git subtree push --prefix="sub dir" --annotate="*" --branch subproj-br \
            ./"sub proj" from-mainline || exit 1
        test "$(git rev-parse subproj-br)" = "$split_hash" || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Check hash of push
test_check_hash_of_push() {
    local test_count=48
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        split_hash=$(git subtree split --prefix="sub dir" \
            --annotate="*") || exit 1
        git subtree push --prefix="sub dir" --annotate="*" --branch subproj-br \
            ./"sub proj" from-mainline || exit 1
        test "$(git rev-parse subproj-br)" = "$split_hash" || exit 1
        # Check hash of split
        new_hash=$(git rev-parse subproj-br^2) || exit 1
        (
            cd ./"sub proj" || exit 1
            subdir_hash=$(git rev-parse HEAD) || exit 1
            test "$new_hash" = "$subdir_hash" || exit 1
        ) || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push "sub dir"/ with --branch for an existing branch
test_push_sub_dir_with_branch_for_an_existing_branch() {
    local test_count=49
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git branch subproj-br FETCH_HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        split_hash=$(git subtree split --prefix="sub dir" \
            --annotate="*") || exit 1
        git subtree push --prefix="sub dir" --annotate="*" --branch subproj-br \
            ./"sub proj" from-mainline || exit 1
        test "$(git rev-parse subproj-br)" = "$split_hash" || exit 1
        test "$split_hash" = \
            "$(git -C "sub proj" rev-parse --verify \
                refs/heads/from-mainline)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push "sub dir"/ with --branch for an incompatible branch
test_push_sub_dir_with_branch_for_an_incompatible_branch() {
    local test_count=50
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git branch init HEAD || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree merge --prefix="sub dir" FETCH_HEAD || exit 1
        __test.must_fail git subtree push --prefix="sub dir" --branch init \
            "./sub proj" from-mainline || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push "sub dir"/ with a local rev
test_push_sub_dir_with_a_local_rev() {
    local test_count=51
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        bad_tree=$(git rev-parse --verify HEAD:"sub dir") || exit 1
        good_tree=$(git rev-parse --verify HEAD^:"sub dir") || exit 1
        git subtree push --prefix="sub dir" --annotate="*" ./"sub proj" \
            HEAD^:from-mainline || exit 1
        split_tree=$(git -C "sub proj" rev-parse --verify \
            refs/heads/from-mainline:) || exit 1
        test "$split_tree" = "$good_tree" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push after annotated tag was added/merged with --squash pre-v2.32.0
test_push_after_annotated_tag_was_added_merged_with_squash_pre_v2() {
    local test_count=52
    __test.create_pre2_32_repo "$test_count" || fail
    __test.create_commit "$test_count-clone" sub/main-sub1 || fail
    git -C "$test_count-clone" subtree push --prefix="sub" \
        "../$test_count-sub" from-mainline || fail
} >&"$_OUT" 2>&1

# Force a push that doesn't fast-forward with a `+` before the refspec
test_push_plus_forces() {
    __test.create_repo repo || fail
    git init -q --bare up.git || fail
    cd repo || fail
    __test.create_commit . lib/one || fail
    __test.create_commit . lib/two || fail
    git subtree push -q --prefix=lib ../up.git main || fail
    git reset -q --hard HEAD~1 || fail
    __test.create_commit . lib/other || fail
    assert_fails "git subtree push -q --prefix=lib ../up.git main"
    assert "git subtree push -q --prefix=lib ../up.git +main"
    assert_equals lib/other "$(git -C ../up.git log -1 --format=%s main)"
} >&"$_OUT" 2>&1
