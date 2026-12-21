#!/bin/bash
# Test detached subtrees: adds and merges without merge commits, whose
# messages carry the subtree commit they merged, and splits of them.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit

source prelude.sh

# Commit a change to a file, with the next date.
# $1: file
# $2: content
# $3: message
__test.change() {
    mkdir -p "$(dirname "$1")" || return 1
    printf '%s\n' "$2" >"$1" || return 1
    git add -- "$1" || return 1
    __test.tick
    git commit -q -m "$3"
}

# Create the upstream repository up.git of the subtree, with the commits s1
# and s2, from a working repository sub.
__test.create_upstream() {
    git init -q --bare up.git || return 1
    git init -q sub || return 1
    (
        cd sub || exit 1
        __test.change a s1 s1 || exit 1
        __test.change b s2 s2 || exit 1
        git push -q ../up.git HEAD:main
    )
}

# Commit to the upstream repository, unless its last commit is that one.
# $1: directory of up.git and sub
# $2: file
# $3: content, also the message
__test.change_upstream() (
    cd "$1/sub" || exit 1
    [[ "$(git -C ../up.git log -1 --format=%s main)" != "$3" ]] || exit 0
    git pull -q ../up.git main || exit 1
    __test.change "$2" "$3" "$3" || exit 1
    git push -q ../up.git HEAD:main
)

# Create a main repository that adds s2 of upstream as lib/, and changes
# lib/ and the main tree.
# $1: directory
# ${@:2}: further arguments of add
__test.start_main() (
    git init -q "$1" || exit 1
    cd "$1" || exit 1
    __test.change m m1 m1 || exit 1
    __test.tick
    git subtree add -q -P lib "${@:2}" ../up.git main || exit 1
    __test.change lib/c local 'change lib' || exit 1
    __test.change m m2 'change main'
)

# Merge the upstream subtree into a main repository, and change lib/.
# $1: directory
# ${@:2}: further arguments of pull
__test.finish_main() (
    cd "$1" || exit 1
    __test.tick
    git subtree pull -q -P lib "${@:2}" ../up.git main || exit 1
    __test.change lib/d local2 'change lib 2'
)

# Create a main repository with an add of s2, changes, and a merge of s3.
# $1: directory
# ${@:2}: further arguments of add and pull
__test.create_main() {
    __test.start_main "$@" || return 1
    __test.change_upstream . a s3 || return 1
    __test.finish_main "$@"
}

# Count the parents of a commit.
# $1: commit
__test.parent_count() {
    local -a parents=()
    read -r -a parents < <(git log -1 --format=%P "$1") || return 1
    printf '%s\n' "${#parents[@]}"
}

# Start each test in an empty directory with the upstream repository.
setup() {
    rm -rf "${TEST_DIR:?}/work"
    mkdir -p "$TEST_DIR/work" || exit 1
    cd "$TEST_DIR/work" || exit 1
    unset test_tick GIT_COMMITTER_DATE GIT_AUTHOR_DATE
    __test.create_upstream >/dev/null 2>&1 || exit 1
}

# Add with one parent, and carry the subtree commit in the message
test_add_detached() {
    local s2='' message=''
    s2="$(git -C up.git rev-parse main)" || fail
    git init -q main || fail
    cd main || fail
    __test.change m m1 m1 || fail
    git subtree add -P lib --detached ../up.git main || fail
    assert_equals 1 "$(__test.parent_count HEAD)"
    assert_equals s2 "$(cat lib/b)"
    message="$(git log -1 --format=%B)" || fail
    assert_matches "BEGIN GIT SUBTREE PACK [0-9]+-----" "$message"
    assert_equals "$s2" "$(git log -1 \
        --format='%(trailers:key=git-subtree-parent,valueonly)' | head -1)"
    assert_equals "$s2" "$(git subtree split -q -P lib)"
} >&"$_OUT" 2>&1

# Split a detached history like one made with merges
test_split_like_merges() {
    local merged='' detached='' s3=''
    # Make both alike, with the same dates
    __test.start_main merged >/dev/null 2>&1 || fail
    unset test_tick
    __test.start_main detached --detached >/dev/null 2>&1 || fail
    __test.change_upstream . a s3 >/dev/null 2>&1 || fail
    local tick="$test_tick"
    __test.finish_main merged >/dev/null 2>&1 || fail
    test_tick="$tick"
    __test.finish_main detached --detached >/dev/null 2>&1 || fail
    s3="$(git -C up.git rev-parse main)" || fail
    assert_equals 2 "$(git -C merged log --merges --oneline | wc -l)"
    assert_equals 0 "$(git -C detached log --merges --oneline | wc -l)"
    merged="$(git -C merged subtree split -q -P lib)" || fail
    detached="$(git -C detached subtree split -q -P lib)" || fail
    # The same trees, the same copies outside the merge, the same parents
    assert_equals "$(git -C merged log --format=%T "$merged")" \
        "$(git -C detached log --format=%T "$detached")"
    assert_equals "$(git -C merged rev-parse "$merged~1^1")" \
        "$(git -C detached rev-parse "$detached~1^1")"
    assert_equals "$s3" "$(git -C detached rev-parse "$detached~1^2")"
    assert_equals "$(git -C merged rev-parse "$merged~1^2")" \
        "$(git -C detached rev-parse "$detached~1^2")"
    # Leave the pack out of the copy of the merge
    assert_not_matches "BEGIN GIT SUBTREE PACK" \
        "$(git -C detached log -1 --format=%B "$detached~1")"
} >&"$_OUT" 2>&1

# Split a fresh clone from the messages alone, and keep it consistent
test_split_fresh_clone() {
    local split='' s2=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    split="$(git -C main subtree split -q -P lib)" || fail
    s2="$(git -C sub rev-parse main~1)" || fail
    git clone -q --no-local main clone || fail
    cd clone || fail
    assert_fails "git cat-file -e $s2"
    assert_equals "$split" "$(git subtree split -q -P lib)"
    assert_equals 2 "$(wc -l <.git/shallow)"
    assert "git fsck --no-progress"
    assert "git gc -q"
    assert_equals "$split" "$(git subtree split -q -P lib)"
} >&"$_OUT" 2>&1

# Push the split of a fresh clone as a fast-forward
test_push_fresh_clone() {
    __test.create_main main --detached >/dev/null 2>&1 || fail
    git clone -q --no-local main clone || fail
    cd clone || fail
    assert "git subtree push -q -P lib ../up.git main"
    assert_equals "change lib 2" "$(git -C ../up.git log -1 --format=%s)"
} >&"$_OUT" 2>&1

# Drop the marks of commits whose history a fetch completed
test_unmark_after_fetch() {
    __test.create_main main --detached >/dev/null 2>&1 || fail
    git clone -q --no-local main clone || fail
    cd clone || fail
    git subtree split -q -P lib >/dev/null || fail
    assert_equals 2 "$(wc -l <.git/shallow)"
    git fetch -q --unshallow ../up.git main || fail
    git subtree split -q -P lib >/dev/null || fail
    assert_fails "test -e .git/shallow"
    assert "git fsck --no-progress"
} >&"$_OUT" 2>&1

# Leave conflicts to git commit, which makes a detached merge
test_merge_conflict() {
    local s3=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    __test.change lib/a mine 'change a' >/dev/null || fail
    __test.change_upstream .. a s4 >/dev/null 2>&1 || fail
    s3="$(git -C ../up.git rev-parse main)" || fail
    assert_status_code 1 "git subtree pull -q -P lib --detached ../up.git main"
    assert_equals "UU lib/a" "$(git status --short)"
    assert "test -f .git/SQUASH_MSG"
    assert_equals "local" "$(cat lib/c)"
    echo resolved >lib/a || fail
    git add lib/a || fail
    git commit -q --no-edit || fail
    assert_equals 1 "$(__test.parent_count HEAD)"
    assert_equals "$s3" "$(git log -1 \
        --format='%(trailers:key=git-subtree-parent,valueonly)' | head -1)"
    assert_equals "$s3" "$(git rev-parse "$(git subtree split -q -P lib)^2")"
} >&"$_OUT" 2>&1

# Keep the link to the subtree through a rebase
test_split_after_rebase() {
    local s1='' s2='' split=''
    s1="$(git -C up.git rev-parse main~1)" || fail
    s2="$(git -C up.git rev-parse main)" || fail
    __test.create_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    git checkout -q -b base main~5 || fail
    __test.change n n1 'new base' >/dev/null || fail
    git checkout -q main || fail
    git rebase -q base || fail
    assert_equals 7 "$(git rev-list --count main)"
    split="$(git subtree split -q -P lib)" || fail
    assert "git merge-base --is-ancestor $s2 $split"
    assert_equals "$s1" "$(git rev-list --max-parents=0 "$split")"
} >&"$_OUT" 2>&1

# Refuse adds above subtree.detachedPackLimit, and change nothing
test_pack_limit() {
    local head=''
    git init -q main || fail
    cd main || fail
    __test.change m m1 m1 || fail
    head="$(git rev-parse HEAD)" || fail
    git config subtree.detachedPackLimit 10 || fail
    assert_fails "git subtree add -q -P lib --detached ../up.git main"
    git subtree add -q -P lib --detached ../up.git main 2>err
    assert "grep -q 'more than subtree.detachedPackLimit' err"
    assert_equals "$head" "$(git rev-parse HEAD)"
} >&"$_OUT" 2>&1

# Take --detached from subtree.detached, unless --no-detached
test_config_default() {
    git init -q main || fail
    cd main || fail
    __test.change m m1 m1 || fail
    git config subtree.detached true || fail
    git subtree add -q -P lib ../up.git main || fail
    assert_equals 1 "$(__test.parent_count HEAD)"
    git subtree add -q -P lib2 --no-detached ../up.git main || fail
    assert_equals 2 "$(__test.parent_count HEAD)"
} >&"$_OUT" 2>&1

# Refuse --squash and --rejoin with detached subtrees
test_refuse_squash_rejoin() {
    git init -q main || fail
    cd main || fail
    __test.change m m1 m1 || fail
    assert_fails "git subtree add -P lib --detached --squash ../up.git main"
    git subtree add -q -P lib --detached ../up.git main || fail
    git config subtree.detached true || fail
    assert_fails "git subtree split -P lib --rejoin"
    assert "git subtree split -q -P lib --rejoin --no-detached"
} >&"$_OUT" 2>&1

# Restore the subtree commits with unpack, and print a pack
test_unpack() {
    local s2='' add=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    s2="$(git -C sub rev-parse main~1)" || fail
    git clone -q --no-local main clone || fail
    cd clone || fail
    add="$(git log --format=%H --grep='^Add ')" || fail
    assert_fails "git cat-file -e $s2"
    assert "git subtree unpack -P lib"
    assert "git cat-file -e $s2"
    assert_equals 2 "$(wc -l <.git/shallow)"
    git subtree unpack --stdout "$add" >pack || fail
    assert_equals PACK "$(head -c 4 pack)"
    assert "git index-pack --stdin <pack"
    assert_fails "git subtree unpack --stdout HEAD"
} >&"$_OUT" 2>&1

# Refuse a git-subtree-parent that isn't an object id, before git sees it
test_refuse_invalid_parent() {
    git init -q main || fail
    cd main || fail
    __test.change lib/a a 'add lib' || fail
    printf '%s\n' 'Detached' '' 'git-subtree-dir: lib' \
        'git-subtree-parent: --output=x' >msg || fail
    __test.change lib/b b x || fail
    git commit -q --amend -F msg || fail
    assert_fails "git subtree split -q -P lib"
    git subtree split -q -P lib 2>err
    assert "grep -q \"invalid git-subtree-parent '--output=x'\" err"
    assert_fails "test -e x"
} >&"$_OUT" 2>&1

# Merge nothing when the subtree has the commit already
test_pull_already_merged() {
    local head=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    head="$(git rev-parse HEAD)" || fail
    git subtree pull -P lib --detached ../up.git main 2>err || fail
    assert "grep -q 'Already up to date.' err"
    assert_equals "$head" "$(git rev-parse HEAD)"
} >&"$_OUT" 2>&1

# Change lib/ in the last commit, like an accidental `git commit --amend`.
__test.amend_lib() {
    echo amended >lib/a || return 1
    git commit -q -a --amend --no-edit
}

# Refuse to split a detached commit whose subtree was changed afterwards
test_refuse_amended() {
    local split='' type=''
    for type in add merge; do
        __test.start_main "$type" --detached >/dev/null 2>&1 || fail
        (
            cd "$type" || exit 1
            # Go back to the add, or go on to a merge
            [[ "$type" != add ]] || git reset -q --hard HEAD~2 || exit 1
            # Merge cleanly to a tree that differs from s3: lib/c is ours
            [[ "$type" != merge ]] || __test.change_upstream .. b s3 ||
                exit 1
            [[ "$type" != merge ]] ||
                git subtree pull -P lib --detached ../up.git main || exit 1
            split="$(git subtree split -q -P lib)" || exit 1
            # A changed message is fine, also with text below the trailers
            git commit -q --amend -m "$(git log -1 --format=%B)" \
                -m 'More text' || exit 1
            test "$(git log -1 --format='%T %P' "$split")" = \
                "$(git log -1 --format='%T %P' \
                    "$(git subtree split -q -P lib)")" || exit 1
            __test.amend_lib || exit 1
            __test.must_fail git subtree split -q -P lib 2>err || exit 1
            grep "in detached commit $(git rev-parse HEAD) was changed" \
                err || exit 1
            # Accept it explicitly, on top of the subtree
            split="$(git subtree split -q -P lib --allow-modified)" ||
                exit 1
            test "$(git show "$split:a")" = amended
        ) >/dev/null 2>&1 || fail "$type"
    done
} >&"$_OUT" 2>&1

# Leave a fresh clone alone when an amend took objects that a pack relied on
test_incomplete_pack() {
    __test.start_main main --detached >/dev/null 2>&1 || fail
    git -C main reset -q --hard HEAD~2 || fail
    (
        cd main || exit 1
        __test.amend_lib
    ) || fail
    git clone -q --no-local main clone || fail
    cd clone || fail
    git subtree split -q -P lib --allow-modified 2>err
    assert "grep -q 'is damaged or lacks objects' err"
    assert_fails "test -e .git/shallow"
    assert_equals "" "$(git fsck --no-progress --lost-found)"
    # The hint: with the subtree commit fetched, it works
    git fetch -q ../up.git main || fail
    assert "git subtree split -q -P lib --allow-modified"
} >&"$_OUT" 2>&1

# Seal an amended commit, and keep all else of it, for any clone
test_seal() {
    local split=''
    __test.start_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    git reset -q --hard HEAD~2 || fail
    __test.amend_lib || fail
    GIT_AUTHOR_NAME=other git commit -q --amend --reset-author -m \
        "$(git log -1 --format=%B)"$'\nReviewed-by: x' || fail
    echo staged >m || fail
    git add m || fail
    git subtree seal || fail
    assert_equals "M  m" "$(git status --short)"
    git reset -q --hard || fail
    assert_equals other "$(git log -1 --format=%an)"
    assert "git log -1 --format=%B | grep -qx 'Reviewed-by: x'"
    assert_equals "$(git rev-parse HEAD:lib)" "$(git log -1 \
        --format='%(trailers:key=git-subtree-tree,valueonly,separator=)')"
    split="$(git subtree split -q -P lib)" || fail
    git clone -q --no-local . ../clone || fail
    cd ../clone || fail
    assert_equals "$split" "$(git subtree split -q -P lib)"
    assert "git fsck --no-progress"
    assert "git gc -q"
    # Change nothing the second time, nor in other commits
    split="$(git rev-parse HEAD)" || fail
    git subtree seal || fail
    assert_equals "$split" "$(git rev-parse HEAD)"
    __test.change m m3 'change main' || fail
    split="$(git rev-parse HEAD)" || fail
    git subtree seal || fail
    assert_equals "$split" "$(git rev-parse HEAD)"
} >&"$_OUT" 2>&1

# Seal the merges of a rebase that drops a change of the subtree
test_seal_in_rebase() {
    __test.create_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    # Drop `change lib`, the third commit
    git rebase -q --onto HEAD~4 HEAD~3 || fail
    assert_fails "git subtree split -q -P lib"
    git rebase -q --exec 'git subtree seal' HEAD~2 || fail
    assert "git subtree split -q -P lib"
    git clone -q --no-local . ../clone || fail
    assert "git -C ../clone subtree split -q -P lib"
    assert "git -C ../clone fsck --no-progress"
} >&"$_OUT" 2>&1

# Carry all objects for any resolution of a conflict
test_conflict_changes_other_files() {
    local split=''
    __test.start_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    __test.change lib/a mine 'change a' || fail
    (
        cd ../sub || exit 1
        __test.change dir/new new new || exit 1
        __test.change b theirs b || exit 1
    ) || fail
    __test.change_upstream .. a s3 || fail
    git subtree pull -q -P lib --detached ../up.git main
    echo resolved >lib/a || fail
    git checkout HEAD -- lib/b || fail
    git rm -q -r -f lib/dir || fail
    git add lib || fail
    git commit -q --no-edit || fail
    split="$(git subtree split -q -P lib)" || fail
    git clone -q --no-local . ../clone || fail
    cd ../clone || fail
    assert_equals "$split" "$(git subtree split -q -P lib)"
    assert "git fsck --no-progress"
    assert "git gc -q"
} >&"$_OUT" 2>&1

# Split a repository that merges, under the same prefix, the split history of
# one with detached subtrees: its copies must not look like detached commits
test_split_after_merge_of_copies() {
    local split=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    split="$(git -C main subtree split -q -P lib)" || fail
    assert_fails "git -C main log --format=%B $split | grep subtree-tree"
    git -C main push -q ../up.git "$split:main" || fail
    git init -q other || fail
    cd other || fail
    __test.change m m1 m1 || fail
    git subtree add -q -P lib ../up.git main || fail
    assert_equals "$split" "$(git subtree split -q -P lib)"
} >&"$_OUT" 2>&1
