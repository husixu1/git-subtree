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

# SPLIT COMMITS RECORDED IN MESSAGES ==========================================

# Create a library lib with commits that a split drops or can't copy: empty
# ones, a merge that could fast-forward, a signature and another encoding.
__test.create_library() {
    git init -q lib || return 1
    (
        cd lib || exit 1
        __test.tick
        git commit -q --allow-empty -m init || exit 1
        __test.change a 1 one || exit 1
        __test.tick
        git commit -q --allow-empty -m empty || exit 1
        git checkout -q -b side || exit 1
        __test.change b 1 'on side' || exit 1
        git checkout -q main || exit 1
        __test.tick
        git merge -q --no-ff -m 'no-ff' side || exit 1
        local tree='' commit=''
        tree="$(git rev-parse 'HEAD^{tree}')" || exit 1
        # End the message without a line break, after bytes of Latin-1
        commit="$(printf '%s\n' "tree $tree" "parent $(git rev-parse HEAD)" \
            'author A <a@b> 1000000000 +0530' \
            'committer C <c@d> 1000000001 -0800' 'encoding ISO-8859-1' \
            'gpgsig -----BEGIN PGP SIGNATURE-----' ' ' ' abc=' \
            ' -----END PGP SIGNATURE-----' '' $'caf\xe9\n\n\n# x  ' |
            head -c -1 | git hash-object -t commit -w --stdin)" || exit 1
        git reset -q --hard "$commit" || exit 1
        __test.change a 2 last
    )
}

# Make each commit of lib one of a new repository proj, under lib/, with
# another author and message, and record the original in it.
__test.adopt_library() {
    git init -q proj || return 1
    (
        cd proj || exit 1
        git fetch -q ../lib main || exit 1
        local -A adopted=()
        local commit='' parent='' new='' tree=''
        local -a parents=()
        while read -r commit; do
            parents=()
            for parent in $(git rev-parse "$commit^@"); do
                parents+=(-p "${adopted[$parent]}")
            done
            git read-tree --empty || exit 1
            git read-tree --prefix=lib/ "$commit" || exit 1
            tree="$(git write-tree)" || exit 1
            __test.tick
            new="$(git commit-tree "$tree" "${parents[@]}" -m other)" ||
                exit 1
            git reset -q --hard "$new" || exit 1
            git subtree seal -q -P lib "$commit" || exit 1
            adopted["$commit"]="$(git rev-parse HEAD)"
        done < <(git rev-list --topo-order --reverse FETCH_HEAD)
    )
}

# Split into the very commits that seal recorded, also in a fresh clone
test_split_recorded_commits() {
    local tip=''
    __test.create_library >/dev/null 2>&1 || fail
    tip="$(git -C lib rev-parse main)" || fail
    __test.adopt_library >/dev/null 2>&1 || fail
    assert_equals "$tip" "$(git -C proj subtree split -q -P lib)"
    git clone -q --no-local proj clone || fail
    cd clone || fail
    assert_fails "git cat-file -e $tip"
    assert_equals "$tip" "$(git subtree split -q -P lib)"
    assert "git fsck --no-progress"
    assert_fails "test -e .git/shallow"
    # Go on from there with ordinary commits
    __test.change lib/a 3 more || fail
    assert_equals "$tip" "$(git rev-parse "$(git subtree split -q -P lib)^")"
} >&"$_OUT" 2>&1

# Keep the split through a rebase that changes authors, dates and messages
test_split_recorded_after_rewrite() {
    local tip=''
    __test.create_library >/dev/null 2>&1 || fail
    tip="$(git -C lib rev-parse main)" || fail
    __test.adopt_library >/dev/null 2>&1 || fail
    cd proj || fail
    # shellcheck disable=SC1003,SC2016 # a script
    printf '%s\n' '#!/bin/bash' 'message="$(git log -1 --format=%B)"' \
        'git commit -q --amend --allow-empty --author="X <x@y>" \' \
        '    -m "new $message"' >../reword || fail
    chmod +x ../reword || fail
    __test.tick
    git rebase -q --root --rebase-merges --exec "$PWD/../reword" \
        >/dev/null 2>&1 || fail
    assert_equals "new other" "$(git log -1 --format=%s)"
    assert_equals "X" "$(git log -1 --format=%an)"
    assert_equals "$tip" "$(git subtree split -q -P lib)"
} >&"$_OUT" 2>&1

# Keep the split commit of a merge when the merge gets another message
test_reword_merge() {
    local split='' message='' plain='' date=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    split="$(git subtree split -q -P lib)" || fail
    git reset -q --hard HEAD^ || fail
    # Record the same commit that split makes without the trailer
    message="$(git log -1 --format=%B)" || fail
    assert_matches "git-subtree-commit: $(git rev-parse "$split^")" "$message"
    date="$(git log -1 --format=%aD)" || fail
    export GIT_AUTHOR_DATE="$date" GIT_COMMITTER_DATE="$date"
    plain="$(grep -v '^git-subtree-commit' <<<"$message" |
        git commit-tree 'HEAD^{tree}' -p HEAD^)" || fail
    assert_equals "$(git rev-parse "$split^")" \
        "$(git subtree split -q -P lib --no-cache "$plain")"
    __test.tick
    git commit -q --amend --author='X <x@y>' -m "new ${message}" || fail
    cd .. || fail
    git clone -q --no-local main clone || fail
    cd clone || fail
    assert_equals "$(git -C ../main rev-parse "$split^")" \
        "$(git subtree split -q -P lib)"
    assert "git fsck --no-progress"
} >&"$_OUT" 2>&1

# Record nothing where split takes the merged commit itself
test_merge_fast_forward_records_nothing() {
    git init -q main || fail
    cd main || fail
    __test.change m m1 m1 || fail
    git subtree add -q -P lib --detached ../up.git main || fail
    __test.change_upstream .. a s3 >/dev/null 2>&1 || fail
    git subtree pull -q -P lib --detached ../up.git main || fail
    assert_not_matches "git-subtree-commit" "$(git log -1 --format=%B)"
    assert_equals "$(git -C ../up.git rev-parse main)" \
        "$(git subtree split -q -P lib)"
} >&"$_OUT" 2>&1

# Leave the split commit out of what unpack restores: its parents may lack
test_unpack_without_split_commit() {
    local split=''
    __test.create_main main --detached >/dev/null 2>&1 || fail
    split="$(git -C main log -1 --skip=1 \
        --format='%(trailers:key=git-subtree-commit,valueonly)' | head -1)"
    git clone -q --no-local main clone || fail
    cd clone || fail
    assert "git subtree unpack"
    assert_fails "git cat-file -e $split"
    assert "git fsck --no-progress"
} >&"$_OUT" 2>&1

# Keep author and message in a split commit after its files were changed
test_seal_changed_recorded_commit() {
    local tip='' split='' content=''
    __test.create_library >/dev/null 2>&1 || fail
    __test.adopt_library >/dev/null 2>&1 || fail
    tip="$(git -C lib rev-parse main^)" || fail
    git clone -q --no-local proj clone || fail
    cd clone || fail
    git reset -q --hard HEAD^ || fail
    echo changed >lib/a || fail
    git commit -q -a --amend --no-edit || fail
    assert_fails "git subtree split -q -P lib"
    split="$(git subtree split -q -P lib --allow-modified)" || fail
    assert_equals A "$(git log -1 --format=%an "$split")"
    assert "git subtree seal"
    split="$(git subtree split -q -P lib)" || fail
    content="$(git cat-file commit "$split" | tr -d '\0')" || fail
    assert_matches "author A <a@b> 1000000000 .0530" "$content"
    assert_not_matches "PGP" "$content"
    assert_equals "$(git -C ../lib rev-parse "$tip^")" \
        "$(git rev-parse "$split^")"
    assert_equals "HEAD is sealed already." "$(git subtree seal)"
} >&"$_OUT" 2>&1

# Warn once when the history before recorded commits changed
test_warn_about_changed_parents() {
    local split='' upper='' tip=''
    __test.create_library >/dev/null 2>&1 || fail
    __test.adopt_library >/dev/null 2>&1 || fail
    cd proj || fail
    # Take the last two commits onto one that has other files elsewhere
    upper="$(git rev-parse HEAD~2)" || fail
    tip="$(git rev-parse HEAD)" || fail
    git reset -q --hard "$upper" || fail
    __test.change lib/z z 'between' || fail
    git rm -q lib/z || fail
    git commit -q -m 'between 2' || fail
    git cherry-pick --allow-empty --keep-redundant-commits \
        "$upper..$tip" >/dev/null 2>&1 || fail
    split="$(git subtree split -q -P lib 2>../err)" || fail
    assert_equals 1 "$(grep -c "^warning: commit" ../err)"
    assert_equals "last" "$(git log -1 --format=%s "$split")"
} >&"$_OUT" 2>&1

# Refuse to record commits that can't be the split commit of HEAD
test_seal_refuses() {
    __test.create_main main --detached >/dev/null 2>&1 || fail
    cd main || fail
    local head='' split=''
    head="$(git rev-parse HEAD)" || fail
    split="$(git subtree split -q -P lib)" || fail
    assert_matches "must provide the --prefix" \
        "$(git subtree seal "$split" 2>&1)"
    assert_matches "differ from 'lib' in HEAD" \
        "$(git subtree seal -P lib "$split^" 2>&1)"
    assert_matches "does not refer to a commit" \
        "$(git subtree seal -P lib none 2>&1)"
    assert_equals "$head" "$(git rev-parse HEAD)"
    assert "git subtree seal -P lib $split"
    assert_matches "detached commit of 'lib' already" \
        "$(git subtree seal -P other "$split" 2>&1)"
    assert_equals "$split" "$(git subtree split -q -P lib)"
} >&"$_OUT" 2>&1

# Take the last of detached commits squashed into one, and its pack
test_split_squashed_detached() {
    local split='' message=''
    __test.create_library >/dev/null 2>&1 || fail
    __test.adopt_library >/dev/null 2>&1 || fail
    message="$(git -C proj log -2 --reverse --format=%B)" || fail
    git -C proj reset -q --soft HEAD~2 || fail
    git -C proj commit -q -m "$message" || fail
    git clone -q --no-local proj clone || fail
    cd clone || fail
    split="$(git subtree split -q -P lib)" || fail
    assert_equals last "$(git log -1 --format=%B "$split")"
    assert_equals "HEAD is sealed already." "$(git subtree seal)"
    # Copy the commit itself without the trailers, but leave out the packs
    message="$(git log -1 --format=%B | grep -v '^git-subtree-commit')" ||
        fail
    git commit -q --amend -m "$message" || fail
    split="$(git subtree split -q -P lib)" || fail
    assert_equals other "$(git log -1 --format=%s "$split")"
    assert_not_matches "SUBTREE PACK|git-subtree-commit" \
        "$(git log -1 --format=%B "$split")"
} >&"$_OUT" 2>&1

# Copy a message as it is that only shows an example of a pack
test_split_keeps_example_of_pack() {
    local message=''
    message=$'docs\n\n-----BEGIN GIT SUBTREE PACK 284-----\nUEFD\n'
    message+=$'-----END GIT SUBTREE PACK-----\n\ngit-subtree-dir: x\n'
    message+=$'git-subtree-tree: 91bc'
    git init -q main || fail
    cd main || fail
    __test.change lib/a 1 "$message" || fail
    assert_equals "$message" \
        "$(git log -1 --format=%B "$(git subtree split -q -P lib)")"
} >&"$_OUT" 2>&1

# Stop where the pack with the split commit is damaged, and name the way out
test_damaged_recorded_pack() {
    local message='' tip=''
    __test.create_library >/dev/null 2>&1 || fail
    __test.adopt_library >/dev/null 2>&1 || fail
    tip="$(git -C lib rev-parse main)" || fail
    message="$(git -C proj log -1 --format=%B | sed 's/^UEFD/UUUU/')" || fail
    git -C proj commit -q --amend -m "$message" || fail
    git clone -q --no-local proj clone || fail
    cd clone || fail
    assert_matches "can't read the split commit $tip" \
        "$(git subtree split -q -P lib 2>&1)"
    # Copy the commit itself without the trailer
    git commit -q --amend -m "$(grep -v git-subtree-commit \
        <<<"$message")" || fail
    assert_equals "$(git -C ../lib rev-parse main^)" \
        "$(git rev-parse "$(git subtree split -q -P lib)^")"
} >&"$_OUT" 2>&1

# Move a library into a directory with the commands of the README, and split
# it into its own commits again. Pass without git filter-repo.
test_move_library_with_filter_repo() {
    git filter-repo --version >/dev/null 2>&1 || return 0
    local tip='' other='' old='' new=''
    __test.create_library >/dev/null 2>&1 || fail
    tip="$(git -C lib rev-parse main)" || fail
    git clone -q --single-branch --no-tags "file://$PWD/lib" proj || fail
    cd proj || fail
    # Add a branch without the library, which must stay as it is
    git checkout -q --orphan other || fail
    git commit -q -m "other history" || fail
    other="$(git rev-parse other)" || fail
    git checkout -q main || fail
    git filter-repo --force --refs HEAD --path-rename :lib/ || fail
    while read -r old new; do
        git checkout -q "$new" || fail
        git subtree seal -q --prefix=lib "$old" || fail
        git replace "$new" HEAD || fail
    done < <(git rev-list HEAD |
        grep -Ff - .git/filter-repo/commit-map)
    git checkout -q main || fail
    git filter-repo --force --refs HEAD --preserve-commit-hashes \
        --replace-refs delete-no-add || fail
    assert_equals "$other" "$(git rev-parse other)"
    git clone -q --no-local . ../clone || fail
    cd ../clone || fail
    assert_equals "$tip" "$(git subtree split -q --prefix=lib)"
    assert_equals "" "$(git for-each-ref refs/replace)"
} >&"$_OUT" 2>&1

# Move a library with the other way of the README, a rebase that seals
test_move_library_with_rebase() {
    git filter-repo --version >/dev/null 2>&1 || return 0
    local tip='' subjects=''
    __test.create_library >/dev/null 2>&1 || fail
    tip="$(git -C lib rev-parse main)" || fail
    subjects="$(git -C lib log --topo-order --format=%s main)" || fail
    git clone -q --single-branch --no-tags "file://$PWD/lib" proj || fail
    cd proj || fail
    git filter-repo --force --refs HEAD --path-rename :lib/ || fail
    cat >.git/seal.sh <<'EOF' || fail
while read -r command first second rest; do
    case $command in
    p*) new=$first ;;
    m*) new=$second ;;
    esac
done <.git/rebase-merge/done
line=$(grep " $new\$" .git/filter-repo/commit-map)
git subtree seal --prefix=lib "${line% *}"
EOF
    git rebase --root --rebase-merges -x 'sh .git/seal.sh' || fail
    git clone -q --no-local . ../clone || fail
    cd ../clone || fail
    assert_equals "$tip" "$(git subtree split -q --prefix=lib)"
    assert_equals "$subjects" "$(git log --topo-order --format=%s)"
} >&"$_OUT" 2>&1

# Split two moved libraries that a rebase interleaved, where one starts with
# an empty commit, so that its directory comes only with a later commit
test_split_interleaved_libraries() {
    local name='' commit='' i=''
    local -A tips=()
    for name in one two; do
        git init -q "$name" || fail
        cd "$name" || fail
        __test.tick
        git commit -q --allow-empty -m "$name init" || fail
        for i in 1 2 3; do
            __test.change "$name" "$i" "$name $i" || fail
        done
        tips["$name"]="$(git rev-parse HEAD)" || fail
        cd .. || fail
    done
    git init -q proj || fail
    cd proj || fail
    # Start with an empty root too, like the main history of a new project
    git commit -q --allow-empty -m 'main init' || fail
    git fetch -q ../one main || fail
    git fetch -q ../two main || fail
    # Take the commits in turns, with two of the first library before each
    for commit in one~3 one~2 two~3 one~1 two~2 main two~1 one~0 two~0; do
        [[ "$commit" != main ]] || {
            __test.change m 1 main || fail
            continue
        }
        name="${commit%~*}"
        commit="${tips[$name]}~${commit#*~}"
        [[ "$commit" == *~3 ]] ||
            __test.change "$name/$name" "$((3 - ${commit#*~}))" x || fail
        [[ "$commit" != *~3 ]] ||
            git commit -q --allow-empty -m x || fail
        git subtree seal -q -P "$name" "$commit" || fail
    done
    for name in one two; do
        assert_equals "${tips[$name]}" \
            "$(git subtree split -q --no-cache -P "$name" 2>&1)"
    done
} >&"$_OUT" 2>&1

# Seal only the commits of a moved library that split can't copy
test_move_library_with_few_seals() {
    git filter-repo --version >/dev/null 2>&1 || return 0
    local tip='' old='' new='' files='' header='' sealed=0
    __test.create_library >/dev/null 2>&1 || fail
    # Sign a commit that changes files, as split can't copy that either
    cd lib || fail
    __test.change c 1 signed || fail
    tip="$(git cat-file commit HEAD)" || fail
    tip="${tip/$'\n\n'/$'\ngpgsig abc\n\n'}"
    tip="$(git hash-object -t commit -w --stdin <<<"$tip")" || fail
    git reset -q --hard "$tip" || fail
    cd .. || fail
    git clone -q --single-branch --no-tags "file://$PWD/lib" proj || fail
    cd proj || fail
    git filter-repo --force --refs HEAD --preserve-commit-hashes \
        --path-rename :lib/ || fail
    while read -r old new; do
        files="$(git diff-tree --root --no-commit-id --name-only "$old")"
        header="$(git cat-file commit "$old")" || fail
        header="${header%%$'\n\n'*}"
        [[ -z "$files" || "$header" == *$'\n'gpgsig* ]] || continue
        git checkout -q "$new" || fail
        git subtree seal -q --prefix=lib "$old" || fail
        git replace "$new" HEAD || fail
        : $((sealed += 1))
    done < <(git rev-list HEAD |
        grep -Ff - .git/filter-repo/commit-map)
    # Expect the three commits without changes, the merge and the signed one
    assert_equals 5 "$sealed"
    git checkout -q main || fail
    git filter-repo --force --refs HEAD --preserve-commit-hashes \
        --replace-refs delete-no-add || fail
    git clone -q --no-local . ../clone || fail
    cd ../clone || fail
    assert_equals "$tip" "$(git subtree split -q --prefix=lib)"
    assert_equals "" "$(git for-each-ref refs/replace)"
} >&"$_OUT" 2>&1
