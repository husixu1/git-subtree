#!/bin/bash
# Test the history that split and rejoin make: ported from git's
# t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Make sure exactly the right set of files ends up in the subproj
test_make_sure_exactly_the_right_set_of_files_ends_up_in_the_subp() {
    local test_count=53
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub3 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1

        __test.write_lines main-sub1 main-sub2 main-sub3 main-sub4 \
            sub1 sub2 sub3 sub4 >expect || exit 1
        git ls-files >actual || exit 1
        __test.cmp expect actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Make sure the subproj *only* contains commits that affect the "sub dir"
test_make_sure_the_subproj_only_contains_commits_that_affect_the() {
    local test_count=54
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub3 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1

        __test.write_lines main-sub1 main-sub2 main-sub3 main-sub4 \
            sub1 sub2 sub3 sub4 >expect || exit 1
        # shellcheck disable=SC2094 # git log reads no file named log
        git log --name-only --pretty=format:"" >log || exit 1
        sort <log | sed "/^\$/ d" >actual || exit 1
        __test.cmp expect actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Make sure exactly the right set of files ends up in the mainline
test_make_sure_exactly_the_right_set_of_files_ends_up_in_the_main() {
    local test_count=55
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub3 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    (
        cd "$test_count" || exit 1
        git st pull --prefix="sub dir" ./"sub proj" HEAD || exit 1

        __test.write_lines main1 main2 >chkm || exit 1
        __test.write_lines main-sub1 main-sub2 main-sub3 main-sub4 \
            >chkms || exit 1
        sed "s,^,sub dir/," chkms >chkms_sub || exit 1
        __test.write_lines sub1 sub2 sub3 sub4 >chks || exit 1
        sed "s,^,sub dir/," chks >chks_sub || exit 1

        cat chkm chkms_sub chks_sub >expect || exit 1
        git ls-files >actual || exit 1
        __test.cmp expect actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Make sure each filename changed exactly once in the entire history
test_make_sure_each_filename_changed_exactly_once_in_the_entire_h() {
    local test_count=56
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git config log.date relative || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub3 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    (
        cd "$test_count" || exit 1
        git st pull --prefix="sub dir" ./"sub proj" HEAD || exit 1

        __test.write_lines main1 main2 >chkm || exit 1
        __test.write_lines sub1 sub2 sub3 sub4 >chks || exit 1
        __test.write_lines main-sub1 main-sub2 main-sub3 main-sub4 \
            >chkms || exit 1
        sed "s,^,sub dir/," chkms >chkms_sub || exit 1

        # main-sub?? and /"sub dir"/main-sub?? both change, because those are
        # the changes that were split into their own history.  And
        # "sub dir"/sub?? never change, since they were *only* changed in the
        # subtree branch.
        # shellcheck disable=SC2094 # git log reads no file named log
        git log --name-only --pretty=format:"" >log || exit 1
        sort <log >sorted-log || exit 1
        sed "/^$/ d" sorted-log >actual || exit 1

        cat chkms chkm chks chkms_sub >expect-unsorted || exit 1
        sort expect-unsorted >expect || exit 1
        __test.cmp expect actual || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Make sure the --rejoin commits never make it into subproj
test_make_sure_the_rejoin_commits_never_make_it_into_subproj() {
    local test_count=57
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub3 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    (
        cd "$test_count" || exit 1
        git st pull --prefix="sub dir" ./"sub proj" HEAD || exit 1
        test "$(git log --pretty=format:"%s" HEAD^2 | grep -i split)" = \
            "" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Make sure no "git st" tagged commits make it into subproj
test_make_sure_no_git_subtree_tagged_commits_make_it_into_subproj() {
    local test_count=58
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub3 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub4 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --annotate="*" --branch \
            subproj-br --rejoin || exit 1
    ) || fail
    (
        cd "$test_count/sub proj" || exit 1
        git fetch .. subproj-br || exit 1
        git merge FETCH_HEAD || exit 1
    ) || fail
    (
        cd "$test_count" || exit 1
        git st pull --prefix="sub dir" ./"sub proj" HEAD || exit 1

        # They are meaningless to subproj since one side of the merge refers to
        # the mainline
        test "$(git log --pretty=format:"%s%n%b" HEAD^2 |
            grep "git-subtree.*:")" = "" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Make sure "git st split" find the correct parent
test_make_sure_git_subtree_split_find_the_correct_parent() {
    local test_count=59
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git branch subproj-ref FETCH_HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --branch subproj-br || exit 1

        # at this point, the new commit parent should be subproj-ref, if it is
        # not, something went wrong (the "newparent" of "HEAD~" commit should
        # have been sub2, but it was not, because its cache was not set to
        # itself)
        test "$(git log --pretty=format:%P -1 subproj-br)" = \
            "$(git rev-parse subproj-ref)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split a new subtree without --onto option
test_split_a_new_subtree_without_onto_option() {
    local test_count=60
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --branch subproj-br || exit 1
    ) || fail
    mkdir "$test_count"/"sub dir2" || fail
    __test.create_commit "$test_count" "sub dir2"/main-sub2 || fail
    (
        cd "$test_count" || exit 1

        # also test that we still can split out an entirely new subtree
        # if the parent of the first commit in the tree is not empty,
        # then the new subtree has accidentally been attached to something
        git st split --prefix="sub dir2" --branch subproj2-br || exit 1
        test "$(git log --pretty=format:%P -1 subproj2-br)" = "" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Verify one file change per commit
test_verify_one_file_change_per_commit() {
    local test_count=61
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git branch sub1 FETCH_HEAD || exit 1
        git st add --prefix="sub dir" sub1 || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir" --branch subproj-br || exit 1
    ) || fail
    mkdir "$test_count"/"sub dir2" || fail
    __test.create_commit "$test_count" "sub dir2"/main-sub2 || fail
    (
        cd "$test_count" || exit 1
        git st split --prefix="sub dir2" --branch subproj2-br || exit 1

        git log --format="%H" >commit-list || exit 1
        while read -r commit; do
            git log -n1 --format="" --name-only "$commit" >file-list || exit 1
            __test.line_count -le 1 file-list || exit 1
        done <commit-list || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Push split to subproj
test_push_split_to_subproj() {
    local test_count=62
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub1 || fail
    __test.create_commit "$test_count" main2 || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    __test.create_commit "$test_count" "sub dir"/main-sub2 || fail
    (
        cd $test_count/"sub proj" || exit 1
        git branch sub-branch-1 || exit 1
        cd .. || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git st merge --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir"/main-sub3 || fail
    (
        cd "$test_count" || exit 1
        git st push ./"sub proj" --prefix "sub dir" sub-branch-1 || exit 1
        cd ./"sub proj" || exit 1
        git checkout sub-branch-1 || exit 1
        test "$(__test.last_commit_subject)" = "sub dir/main-sub3" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split --ignore-joins respects subtree add
test_split_ignore_joins_respects_subtree_add() {
    local test_count=63
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1
        __test.commit main_must_not_be_in_subtree || exit 1
        __test.create_subtree_add . mksubtree sub sub1 || exit 1
        __test.commit sub/sub2 || exit 1
        __test.commit main_must_not_be_in_subtree2 || exit 1
        git st split --prefix sub -b first_split --rejoin || exit 1
        __test.commit sub/sub3 || exit 1
        no_ignore_joins="$(git st split --prefix sub \
            -b no_ignore_joins)" || exit 1
        ignore_joins="$(git st split --prefix sub --ignore-joins \
            -b ignore_joins)" || exit 1
        git checkout ignore_joins || exit 1
        __test.path_is_file sub1.t || exit 1
        __test.path_is_file sub2.t || exit 1
        __test.path_is_file sub3.t || exit 1
        ! __test.path_is_file main_must_not_be_in_subtree.t || exit 1
        ! __test.path_is_file main_must_not_be_in_subtree2.t || exit 1
        test -z \
            "$(git log -1 --grep "Add sub/ from commit" ignore_joins)" || exit 1
        test "$no_ignore_joins" = "$ignore_joins" || exit 1
        test "$(git rev-list --count ignore_joins)" -eq 3 || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split links out-of-tree pre --rejoin commits with post --rejoin commits
test_split_links_out_of_tree_pre_rejoin_commits_with_post_rejoin() {
    local test_count=64
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1
        __test.commit main_must_not_be_in_subtree || exit 1
        mkdir sub || exit 1
        __test.commit sub/sub1 || exit 1
        __test.commit sub/sub2 || exit 1
        git st split --prefix sub --rejoin || exit 1
        test "$(git rev-list --count HEAD)" -eq 6 || exit 1
        git checkout sub/sub1 || exit 1
        git checkout -b new_work_based_on_prejoin || exit 1
        __test.commit main_must_not_be_in_subtree2 || exit 1
        git checkout main || exit 1
        git merge --no-ff new_work_based_on_prejoin || exit 1
        __test.commit sub/sub3 || exit 1
        git st split -d --prefix sub -b second_split || exit 1
        git checkout second_split || exit 1
        __test.path_is_file sub1.t || exit 1
        __test.path_is_file sub2.t || exit 1
        __test.path_is_file sub3.t || exit 1
        ! __test.path_is_file main_must_not_be_in_subtree.t || exit 1
        ! __test.path_is_file main_must_not_be_in_subtree2.t || exit 1
        test "$(git rev-list --count --merges second_split)" -eq 0 || exit 1
        test "$(git rev-list --count second_split)" -eq 3 || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split preserves merges with unrelated history
test_split_preserves_merges_with_unrelated_history() {
    local test_count=65
    __test.create_repo "$test_count" || fail
    (
        cd "$test_count" || exit 1
        __test.commit main_must_not_be_in_subtree || exit 1
        mkdir sub || exit 1
        __test.commit sub/sub1 || exit 1
        git checkout --orphan new_history || exit 1
        git checkout sub/sub1 -- . || exit 1
        git add . || exit 1
        git commit -m "treesame history but not a merge-base" || exit 1
        git checkout main || exit 1
        git merge --allow-unrelated-histories --no-ff new_history || exit 1
        test "$(git rev-parse "HEAD^1^{tree}")" = \
            "$(git rev-parse "HEAD^2^{tree}")" || exit 1
        __test.commit sub/sub2 || exit 1
        git st split -d --prefix sub -b split_of_merges || exit 1
        test "$(git rev-list --count split_of_merges)" -eq 4 || exit 1
        test -n "$(git rev-list --merges HEAD~)" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Subtree descendant check
test_subtree_descendant_check() {
    local test_count=66
    __test.create_repo "$test_count" || fail
    __test.create_commit "$test_count" folder_subtree/a || fail
    (
        cd "$test_count" || exit 1
        git branch branch || exit 1
    ) || fail
    __test.create_commit "$test_count" folder_subtree/0 || fail
    __test.create_commit "$test_count" folder_subtree/b || fail
    cherry=$(cd "$test_count" && git rev-parse HEAD) || fail
    (
        cd "$test_count" || exit 1
        git checkout branch || exit 1
    ) || fail
    __test.create_commit "$test_count" commit_on_branch || fail
    (
        cd "$test_count" || exit 1
        git cherry-pick "$cherry" || exit 1
        git checkout main || exit 1
        git merge -m "merge should be kept on subtree" branch || exit 1
        git branch no_subtree_work_branch || exit 1
    ) || fail
    __test.create_commit "$test_count" folder_subtree/d || fail
    (
        cd "$test_count" || exit 1
        git checkout no_subtree_work_branch || exit 1
    ) || fail
    __test.create_commit "$test_count" not_a_subtree_change || fail
    (
        cd "$test_count" || exit 1
        git checkout main || exit 1
        git merge -m "merge should be skipped on subtree" \
            no_subtree_work_branch || exit 1

        git st split --prefix folder_subtree/ --branch subtree_tip \
            main || exit 1
        git st split --prefix folder_subtree/ --branch subtree_branch \
            branch || exit 1
        test "$(git rev-list --count subtree_tip..subtree_branch)" = 0 || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Print the version, also outside of a repository, and take nothing else
test_version() {
    mkdir outside || fail
    cd outside || fail
    export GIT_CEILING_DIRECTORIES="${PWD%/*}"
    assert_fails "git rev-parse --git-dir"
    assert_equals "git st version 0.1" "$(git st version)"
    assert_fails "git st version extra"
    assert_fails "git st version --quiet"
    assert_equals "fatal: version takes no arguments" \
        "$(git st version extra 2>&1)"
} >&"$_OUT" 2>&1
