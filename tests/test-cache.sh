#!/bin/bash
# Test the cache of split: later splits process only new commits, and give
# the same commits as a full split, also after rebases and git's gc.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit

source prelude.sh

# Create a repository with a history that changes lib/ and the main tree.
# $1: directory
# $2: number of commits
__test.create_history() (
    local count=0
    __test.create_repo "$1" || exit 1
    cd "$1" || exit 1
    mkdir lib || exit 1
    for ((count = 1; count <= $2; count++)); do
        echo "$count" >|lib/file || exit 1
        echo "$count" >|"main$((count % 3))" || exit 1
        git add -A || exit 1
        __test.tick
        git commit -q -m "commit $count" || exit 1
    done
)

# Split lib/ of a commit, and print the split commit.
# $@: further arguments of split
__test.split() { git subtree split --prefix=lib "$@" 2>/dev/null; }

# Count the commits that a split processes, from its debug output.
# $@: further arguments of split
__test.count_processed() {
    git subtree split --prefix=lib --debug "$@" 2>&1 >/dev/null |
        grep -c '^ *Processing commit'
}

# Check that a split with the cache gives what a full split gives.
# $@: further arguments of split
__test.check_same_as_full() {
    local cached='' full=''
    cached="$(__test.split "$@")" || return 1
    full="$(__test.split --no-cache "$@")" || return 1
    [[ -n "$cached" && "$cached" == "$full" ]] || {
        echo "cached $cached, full $full" >&2
        return 1
    }
}

# Process only the commits since the last split, with the same result
test_split_is_incremental() {
    __test.create_history repo 20 || fail
    cd repo || fail
    assert_equals 15 "$(__test.count_processed HEAD~5)"
    assert_equals 5 "$(__test.count_processed)"
    assert_equals 0 "$(__test.count_processed)"
    assert "__test.check_same_as_full"
    assert "__test.check_same_as_full HEAD~10"
} >&"$_OUT" 2>&1

# Keep merges of branches that change the subtree
test_split_with_merges() {
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    git checkout -q -b side HEAD~3 || fail
    __test.commit lib/side || fail
    __test.commit main-side || fail
    git checkout -q main || fail
    __test.commit lib/after || fail
    git merge -q -m merge side || fail
    # lib/side, main-side, lib/after and the merge
    assert_equals 4 "$(__test.count_processed)"
    assert "__test.check_same_as_full"
    assert "__test.check_same_as_full side"
} >&"$_OUT" 2>&1

# Split rewritten commits again, and the others from the cache
test_split_after_rebase() {
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    git reset -q --hard HEAD~3 || fail
    __test.commit lib/rewritten || fail
    __test.commit main-rewritten || fail
    assert_equals 2 "$(__test.count_processed)"
    assert "__test.check_same_as_full"
} >&"$_OUT" 2>&1

# Split commits again whose split commits git pruned
test_split_after_gc() {
    local map=''
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    map="$(echo .git/subtree-cache/*/map)"
    # Let all split commits point to one that doesn't exist
    sed -i 's/ .*/ 0123456789012345678901234567890123456789/' "$map" || fail
    assert_equals 10 "$(__test.count_processed)"
    assert "__test.check_same_as_full"
} >&"$_OUT" 2>&1

# Keep a cache per set of options, and per rejoin in history
test_cache_per_options() {
    local -a dirs=()
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    __test.split --annotate='(lib) ' >/dev/null || fail
    dirs=(.git/subtree-cache/*)
    assert_equals 2 "${#dirs[@]}"
    assert "__test.check_same_as_full --annotate='(lib) '"
    git subtree split -q --prefix=lib --rejoin >/dev/null 2>&1 || fail
    __test.commit lib/after || fail
    assert "__test.check_same_as_full"
} >&"$_OUT" 2>&1

# Rebuild the cache with --no-cache, and keep the split commit with a ref
test_no_cache() {
    local split=''
    __test.create_history repo 10 || fail
    cd repo || fail
    split="$(__test.split)" || fail
    assert_equals 10 "$(__test.count_processed --no-cache)"
    assert_equals 0 "$(__test.count_processed)"
    assert_equals "$split" \
        "$(git for-each-ref --format='%(objectname)' refs/subtree-cache)"
} >&"$_OUT" 2>&1

# Split an older commit after a newer one from the cache
test_split_older_commit() {
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    assert_equals 0 "$(__test.count_processed HEAD~4)"
    assert "__test.check_same_as_full HEAD~4"
} >&"$_OUT" 2>&1
