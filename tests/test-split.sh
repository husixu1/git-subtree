#!/bin/bash
# Test git subtree split: ported from git's t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Split requires option --prefix
test_split_requires_option_prefix() {
    local test_count=16
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
        echo "fatal: you must provide the --prefix option." >expected || exit 1
        __test.must_fail git subtree split >actual 2>&1 || exit 1
        __test.cmp expected actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split requires path given by option --prefix must exist
test_split_requires_path_given_by_option_prefix_must_exist() {
    local test_count=17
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
        __test.must_fail git subtree split --prefix=non-existent-directory \
            >actual 2>&1 || exit 1
        __test.cmp expected actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split works when prefix exists in commit but not in working tree
test_split_works_when_prefix_exists_in_commit_but_not_in_working() {
    local test_count=18
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1

        # create subtree
        mkdir pkg || exit 1
        echo ok >pkg/file || exit 1
        git add pkg || exit 1
        git commit -m "add pkg" || exit 1
        good=$(git rev-parse HEAD) || exit 1

        # remove it from working tree in later commit
        git rm -r pkg || exit 1
        git commit -m "remove pkg" || exit 1

        # must still be able to split using the old commit
        git subtree split --prefix=pkg "$good" >out || exit 1
        test -s out || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split rejects flags for add
test_split_rejects_flags_for_add() {
    local test_count=19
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
        __test.wrong_flag git subtree split --prefix="sub dir" \
            --squash || exit 1
        __test.wrong_flag git subtree split --prefix="sub dir" \
            --message=foo || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split sub dir/ with --rejoin
test_split_sub_dir_with_rejoin() {
    local test_count=20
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
        git subtree split --prefix="sub dir" --annotate="*" -b spl \
            --rejoin || exit 1
        test "$(__test.last_commit_subject)" = \
            "Split 'sub dir/' into commit '$split_hash'" || exit 1
        test "$(git rev-list --count spl)" -eq 5 || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split with multiple subtrees
test_split_with_multiple_subtrees() {
    local test_count=21
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/subA" || fail
    __test.create_repo "$test_count/subB" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/subA" subA1 || fail
    __test.create_commit "$test_count/subA" subA2 || fail
    __test.create_commit "$test_count/subA" subA3 || fail
    __test.create_commit "$test_count/subB" subB1 || fail
    git -C "$test_count" fetch ./subA HEAD || fail
    git -C "$test_count" subtree add --prefix=subADir FETCH_HEAD || fail
    git -C "$test_count" fetch ./subB HEAD || fail
    git -C "$test_count" subtree add --prefix=subBDir FETCH_HEAD || fail
    test "$(git -C "$test_count" rev-list --count main)" -eq 7 || fail
    __test.create_commit "$test_count" subADir/main-subA1 || fail
    __test.create_commit "$test_count" subBDir/main-subB1 || fail
    git -C "$test_count" subtree split --prefix=subADir \
        --squash --rejoin -m "Sub A Split 1" -b a1 || fail
    test "$(git -C "$test_count" rev-list --count main..a1)" -eq 1 || fail
    git -C "$test_count" subtree split --prefix=subBDir \
        --squash --rejoin -m "Sub B Split 1" -b b1 || fail
    test "$(git -C "$test_count" rev-list --count main..b1)" -eq 1 || fail
    __test.create_commit "$test_count" subADir/main-subA2 || fail
    __test.create_commit "$test_count" subBDir/main-subB2 || fail
    git -C "$test_count" subtree split --prefix=subADir \
        --squash --rejoin -m "Sub A Split 2" -b a2 || fail
    test "$(git -C "$test_count" rev-list --count main..a2)" -eq 2 || fail
    test "$(git -C "$test_count" rev-list --count a1..a2)" -eq 1 || fail
    git -C "$test_count" subtree split --prefix=subBDir \
        --squash --rejoin -d -m "Sub B Split 1" -b b2 || fail
    test "$(git -C "$test_count" rev-list --count main..b2)" -eq 2 || fail
    test "$(git -C "$test_count" rev-list --count b1..b2)" -eq 1 || fail
} >&"$_OUT" 2>&1

# Split keeps nested subtrees that are part of the split
test_split_keeps_nested_subtrees_that_are_part_of_the_split() {
    local test_count=22
    local is_squashed=''
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1
        mkdir subA || exit 1
        __test.commit subA/file1 || exit 1
        __test.create_subtree_add \
            . mksubtree subA/subB file2 ${is_squashed:+--squash} || exit 1
        __test.path_is_file subA/file1.t || exit 1
        __test.path_is_file subA/subB/file2.t || exit 1
        git subtree split --prefix=subA --branch=bsplit || exit 1
        test "$(git rev-list --count bsplit)" -eq 2 || exit 1
        git checkout bsplit || exit 1
        __test.path_is_file file1.t || exit 1
        __test.path_is_file subB/file2.t || exit 1
        git checkout mksubtree || exit 1
        git branch -D bsplit || exit 1
        __test.commit file3 || exit 1
        git checkout main || exit 1
        git subtree merge \
            ${is_squashed:+--squash} \
            --prefix=subA/subB mksubtree || exit 1
        __test.path_is_file subA/subB/file3.t || exit 1
        git subtree split --prefix=subA --branch=bsplit || exit 1
        test "$(git rev-list --count bsplit)" -eq 3 || exit 1
        git checkout bsplit || exit 1
        __test.path_is_file file1.t || exit 1
        __test.path_is_file subB/file2.t || exit 1
        __test.path_is_file subB/file3.t || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split keeps nested --squash subtrees that are part of the split
test_split_keeps_nested_squash_subtrees_that_are_part_of_the_spli() {
    local test_count=23
    local is_squashed=y
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1
        mkdir subA || exit 1
        __test.commit subA/file1 || exit 1
        __test.create_subtree_add \
            . mksubtree subA/subB file2 ${is_squashed:+--squash} || exit 1
        __test.path_is_file subA/file1.t || exit 1
        __test.path_is_file subA/subB/file2.t || exit 1
        git subtree split --prefix=subA --branch=bsplit || exit 1
        test "$(git rev-list --count bsplit)" -eq 2 || exit 1
        git checkout bsplit || exit 1
        __test.path_is_file file1.t || exit 1
        __test.path_is_file subB/file2.t || exit 1
        git checkout mksubtree || exit 1
        git branch -D bsplit || exit 1
        __test.commit file3 || exit 1
        git checkout main || exit 1
        git subtree merge \
            ${is_squashed:+--squash} \
            --prefix=subA/subB mksubtree || exit 1
        __test.path_is_file subA/subB/file3.t || exit 1
        git subtree split --prefix=subA --branch=bsplit || exit 1
        test "$(git rev-list --count bsplit)" -eq 3 || exit 1
        git checkout bsplit || exit 1
        __test.path_is_file file1.t || exit 1
        __test.path_is_file subB/file2.t || exit 1
        __test.path_is_file subB/file3.t || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split with rebased subtree commit
test_split_with_rebased_subtree_commit() {
    local test_count=24
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1
        __test.commit file0 || exit 1
        __test.create_subtree_add \
            . mksubtree subA file1 --squash || exit 1
        __test.path_is_file subA/file1.t || exit 1
        mkdir subB || exit 1
        __test.commit subB/bfile || exit 1
        git commit --amend -F - <<'EOF' || exit 1
Squashed 'subB/' content from commit 'badf00da911bbe895347b4b236f5461d55dc9877'

Simulate a cherry-picked or rebased subtree commit.

git-subtree-dir: subB
git-subtree-split: badf00da911bbe895347b4b236f5461d55dc9877
EOF
        __test.commit subA/file2 || exit 1
        __test.commit subB/bfile2 || exit 1
        git commit --amend -F - <<'EOF' || exit 1
Split 'subB/' into commit 'badf00da911bbe895347b4b236f5461d55dc9877'

Simulate a cherry-picked or rebased subtree commit.

git-subtree-dir: subB
git-subtree-mainline: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
git-subtree-split: badf00da911bbe895347b4b236f5461d55dc9877
EOF
        git subtree split --prefix=subA --branch=bsplit || exit 1
        git checkout bsplit || exit 1
        __test.path_is_file file1.t || exit 1
        __test.path_is_file file2.t || exit 1
        test "$(__test.last_commit_subject)" = "subA/file2" || exit 1
        test "$(git rev-list --count bsplit)" -eq 2 || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split sub dir/ with --rejoin from scratch
test_split_sub_dir_with_rejoin_from_scratch() {
    local test_count=25
    __test.create_repo "$test_count" || fail
    __test.create_commit "$test_count" main1 || fail
    (
        cd "$test_count" || exit 1
        mkdir "sub dir" || exit 1
        echo file >"sub dir"/file || exit 1
        git add "sub dir/file" || exit 1
        git commit -m"sub dir file" || exit 1
        split_hash=$(git subtree split --prefix="sub dir" --rejoin) || exit 1
        git subtree split --prefix="sub dir" --rejoin || exit 1
        test "$(__test.last_commit_subject)" = \
            "Split 'sub dir/' into commit '$split_hash'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split sub dir/ with --rejoin and --message
test_split_sub_dir_with_rejoin_and_message() {
    local test_count=26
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
        git subtree split --prefix="sub dir" --message="Split & rejoin" \
            --annotate="*" --rejoin || exit 1
        test "$(__test.last_commit_subject)" = "Split & rejoin" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split "sub dir"/ with --rejoin and --squash
test_split_sub_dir_with_rejoin_and_squash() {
    local test_count=27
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

        SPLIT=$(git subtree split --prefix="sub dir" --annotate="*" \
            --rejoin --squash) || exit 1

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
    ) || fail
} >&"$_OUT" 2>&1

# Split then pull "sub dir"/ with --rejoin and --squash
test_split_then_pull_sub_dir_with_rejoin_and_squash() {
    local test_count=28
    # 1. "add"
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    git -C "$test_count" subtree --prefix="sub dir" add --squash ./"sub proj" \
        HEAD || fail

    # 2. commit from parent
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail

    # 3. "split --rejoin --squash"
    git -C "$test_count" subtree --prefix="sub dir" split --rejoin \
        --squash || fail

    # 4. "pull --squash"
    __test.create_commit "$test_count/sub proj" sub2 || fail
    git -C "$test_count" subtree -d --prefix="sub dir" pull --squash \
        ./"sub proj" HEAD || fail

    __test.must_fail git merge-base HEAD FETCH_HEAD || fail
} >&"$_OUT" 2>&1

# Split "sub dir"/ with --branch
test_split_sub_dir_with_branch() {
    local test_count=29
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
        git subtree split --prefix="sub dir" --annotate="*" --branch \
            subproj-br || exit 1
        test "$(git rev-parse subproj-br)" = "$split_hash" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Check hash of split
test_check_hash_of_split() {
    local test_count=30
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
        git subtree split --prefix="sub dir" --annotate="*" --branch \
            subproj-br || exit 1
        test "$(git rev-parse subproj-br)" = "$split_hash" || exit 1
        # Check hash of split
        new_hash=$(git rev-parse subproj-br^2) || exit 1
        (
            cd ./"sub proj" || exit 1
            subdir_hash=$(git rev-parse HEAD) || exit 1
            test "$new_hash" = "$subdir_hash" || exit 1
        ) || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split "sub dir"/ with --branch for an existing branch
test_split_sub_dir_with_branch_for_an_existing_branch() {
    local test_count=31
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
        git subtree split --prefix="sub dir" --annotate="*" --branch \
            subproj-br || exit 1
        test "$(git rev-parse subproj-br)" = "$split_hash" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split "sub dir"/ with --branch for an incompatible branch
test_split_sub_dir_with_branch_for_an_incompatible_branch() {
    local test_count=32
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
        __test.must_fail git subtree split --prefix="sub dir" --branch \
            init || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split after annotated tag was added/merged with --squash pre-v2.32.0
test_split_after_annotated_tag_was_added_merged_with_squash_pre_v() {
    local test_count=33
    __test.create_pre2_32_repo "$test_count" || fail
    __test.must_fail git -C "$test_count-clone" subtree split --prefix="sub" \
        HEAD || fail
    git -C "$test_count-clone" subtree split --prefix="sub" HEAD \
        "../$test_count-sub" || fail
} >&"$_OUT" 2>&1

# Move --branch back after a reset of the main history only with --force
test_split_branch_force() {
    local old='' new=''
    __test.create_repo repo || fail
    cd repo || fail
    __test.create_commit . lib/one || fail
    __test.create_commit . lib/two || fail
    __test.create_commit . lib/three || fail
    old="$(git subtree split -q --prefix=lib --branch=split)" || fail
    git reset -q --hard HEAD~2 || fail
    git subtree split -q --prefix=lib --branch=split 2>err
    assert_status_code 1 "git subtree split -q --prefix=lib --branch=split"
    assert "grep -q 'hint: use --force' err"
    assert_equals "$old" "$(git rev-parse split)"
    new="$(git subtree split --prefix=lib --branch=split --force 2>err)" ||
        fail
    assert_equals "$new" "$(git rev-parse split)"
    assert "grep -q \"Reset branch 'split'\" err"
    assert_fails "git merge-base --is-ancestor $old $new"
} >&"$_OUT" 2>&1

# Split a deletion of the directory as one, and leave the commits of the main
# history out that follow until it is there again
test_split_after_deleted_directory() {
    git init -q main || fail
    cd main || fail
    __test.create_commit . lib/a || fail
    __test.create_commit . m1 || fail
    git rm -rq lib || fail
    git commit -q -m 'delete lib' || fail
    __test.create_commit . m2 || fail
    __test.create_commit . m3 || fail
    __test.create_commit . lib/b || fail
    local split=''
    split="$(git subtree split -q -P lib)" || fail
    assert_equals $'lib/b\ndelete lib\nlib/a' \
        "$(git log --format=%s "$split")"
    assert_equals b "$(git ls-tree --name-only "$split")"
    assert_equals "" "$(git ls-tree --name-only "$split^")"
} >&"$_OUT" 2>&1

# Leave a branch out that started before the add, and was merged after it
test_split_with_branch_from_before_add() {
    git init -q lib || fail
    __test.create_commit lib l1 || fail
    git init -q main || fail
    cd main || fail
    __test.create_commit . m1 || fail
    git branch side || fail
    git fetch -q ../lib HEAD || fail
    git subtree add -q -P lib FETCH_HEAD || fail
    __test.create_commit . lib/a || fail
    git checkout -q side || fail
    __test.create_commit . s1 || fail
    git checkout -q main || fail
    git merge -q --no-ff -m merge side || fail
    __test.create_commit . lib/b || fail
    assert_equals $'lib/b\nlib/a\nl1' \
        "$(git log --format=%s "$(git subtree split -q -P lib)")"
} >&"$_OUT" 2>&1

# Update a branch that shares its name with the HEAD of a remote
test_split_branch_named_like_remote() {
    git init -q main || fail
    cd main || fail
    __test.create_commit . lib/a || fail
    git subtree split -q -P lib -b st/lib || fail
    git update-ref refs/remotes/st/lib/main HEAD || fail
    git symbolic-ref refs/remotes/st/lib/HEAD refs/remotes/st/lib/main || fail
    __test.create_commit . lib/b || fail
    assert_not_matches ambiguous \
        "$(git subtree split -P lib -b st/lib 2>&1)"
    assert_equals lib/b "$(git log -1 --format=%s refs/heads/st/lib)"
} >&"$_OUT" 2>&1
