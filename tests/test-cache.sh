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
__test.split() { git st split --prefix=lib "$@" 2>/dev/null; }

# Count the commits that a split processes, from its debug output.
# $@: further arguments of split
__test.count_processed() {
    git st split --prefix=lib --debug "$@" 2>&1 >/dev/null |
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
    git st split -q --prefix=lib --rejoin >/dev/null 2>&1 || fail
    __test.commit lib/after || fail
    assert "__test.check_same_as_full"
} >&"$_OUT" 2>&1

# Rebuild the cache with --no-cache, and keep the split commit in a reflog
test_no_cache() {
    local split=''
    __test.create_history repo 10 || fail
    cd repo || fail
    split="$(__test.split)" || fail
    assert_equals 10 "$(__test.count_processed --no-cache)"
    assert_equals 0 "$(__test.count_processed)"
    assert_equals "$split" "$(git rev-parse \
        "$(git for-each-ref --format='%(refname)' refs/subtree-cache)@{1}")"
} >&"$_OUT" 2>&1

# Keep split commits out of `log --all`, and from gc until their reflog
# entries expire
test_reflog_keeps_split_commits() {
    local split=''
    __test.create_history repo 5 || fail
    cd repo || fail
    split="$(__test.split)" || fail
    assert_equals "$(git rev-list main)" "$(git rev-list --all)"
    git gc -q --prune=now || fail
    assert "git cat-file -e $split"
    assert_equals 0 "$(__test.count_processed)"
    git reflog expire --expire-unreachable=now --all || fail
    git gc -q --prune=now || fail
    assert_fails "git cat-file -e $split"
    assert_equals "$split" "$(__test.split)"
} >&"$_OUT" 2>&1

# Split an older commit after a newer one from the cache
test_split_older_commit() {
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    assert_equals 0 "$(__test.count_processed HEAD~4)"
    assert "__test.check_same_as_full HEAD~4"
} >&"$_OUT" 2>&1

# Print the directory of the only cache.
__test.cache_dir() {
    local -a dirs=(.git/subtree-cache/*)
    [[ ${#dirs[@]} -eq 1 ]] || return 1
    printf '%s\n' "${dirs[0]}"
}

# Drop the entries of commits that a rebase replaced, once git pruned them
test_drop_rebased_entries() {
    local cache=''
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    git reset -q --hard HEAD~3 || fail
    __test.commit lib/rewritten || fail
    __test.commit lib/rewritten2 || fail
    __test.split >/dev/null || fail
    git reflog expire --expire=now --all || fail
    git gc -q --prune=now || fail
    assert "__test.check_same_as_full"
    cache="$(__test.cache_dir)" || fail
    # 7 kept commits and the 2 new ones
    assert_equals 9 "$(wc -l <"$cache/map")"
    assert_equals "$(git rev-parse HEAD)" "$(cat "$cache/tips")"
} >&"$_OUT" 2>&1

# Keep only tips on branches that the others don't contain
test_keep_tips_of_branches() {
    local cache=''
    __test.create_history repo 10 || fail
    cd repo || fail
    git branch side HEAD~2 || fail
    git checkout -q side || fail
    __test.commit --no-tag lib/side || fail
    __test.split >/dev/null || fail
    git checkout -q main || fail
    __test.split HEAD~4 >/dev/null || fail
    __test.split >/dev/null || fail
    cache="$(__test.cache_dir)" || fail
    assert_equals "$(git rev-parse main side | sort)" \
        "$(sort "$cache/tips")"
    git branch -q -D side || fail
    __test.split >/dev/null || fail
    assert_equals "$(git rev-parse main)" "$(cat "$cache/tips")"
} >&"$_OUT" 2>&1

# Remove all but the newest 3 other caches of the same options, and caches
# unused for 90 days, with their refs
test_prune_caches() {
    local cache='' options='' name=''
    __test.create_history repo 10 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    cache="$(__test.cache_dir)" || fail
    name="${cache##*/}"
    options="${name%%-*}"
    __test.make_cache() {
        mkdir ".git/subtree-cache/$1" || return 1
        touch -d "$2" ".git/subtree-cache/$1" || return 1
        git update-ref "refs/subtree-cache/$1" HEAD || return 1
    }
    __test.make_cache "$options-a" '1 day ago' || fail
    __test.make_cache "$options-b" '2 days ago' || fail
    __test.make_cache "$options-c" '3 days ago' || fail
    __test.make_cache "$options-d" '4 days ago' || fail
    __test.make_cache other-x '5 days ago' || fail
    __test.make_cache other-y '100 days ago' || fail
    __test.make_cache 12345 '100 days ago' || fail
    unset -f __test.make_cache
    __test.split >/dev/null || fail
    local -a caches=(.git/subtree-cache/*)
    assert_equals \
        "$(printf '%s\n' "$name" "$options"-{a,b,c} other-x | sort)" \
        "$(printf '%s\n' "${caches[@]##*/}" | sort)"
    assert_equals \
        "$(printf 'refs/subtree-cache/%s\n' "${caches[@]##*/}" | sort)" \
        "$(git for-each-ref --format='%(refname)' refs/subtree-cache | sort)"
} >&"$_OUT" 2>&1

# Drop the caches of one subtree or of all, so that gc prunes their commits
test_drop_cache() {
    local split='' split2=''
    __test.create_history repo 5 || fail
    cd repo || fail
    mkdir lib2 || fail
    echo 1 >lib2/file || fail
    git add lib2 || fail
    __test.tick
    git commit -q -m lib2 || fail
    split="$(__test.split)" || fail
    split2="$(git st split --prefix=lib2 2>/dev/null)" || fail
    assert_equals 2 "$(git for-each-ref refs/subtree-cache | wc -l)"
    git st drop-cache --prefix=lib >/dev/null || fail
    assert_equals "$split2" "$(git rev-parse \
        "$(git for-each-ref --format='%(refname)' refs/subtree-cache)@{1}")"
    local -a caches=(.git/subtree-cache/*)
    assert_equals 1 "${#caches[@]}"
    assert_equals lib2 "$(cat "${caches[0]}/prefix")"
    # Drop a cache without a prefix file, as older versions made them
    rm "${caches[0]}/prefix" || fail
    git st drop-cache --prefix=lib >/dev/null || fail
    assert_equals "" "$(git for-each-ref refs/subtree-cache)"
    git st drop-cache >/dev/null || fail
    assert_fails "test -e .git/subtree-cache"
    git reflog expire --expire-unreachable=now --all || fail
    git gc -q --prune=now || fail
    assert_fails "git cat-file -e $split"
    assert_fails "git cat-file -e $split2"
} >&"$_OUT" 2>&1

# Name caches by the major version, so that a new one splits again
test_cache_of_major_version() {
    local version='' options_hash=''
    __test.create_history repo 3 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    version="$(git st version)" || fail
    version="${version##* }"
    options_hash="$(printf '%s\n' "${version%%.*}" lib '' '' '' false |
        git hash-object --stdin)" || fail
    local -a caches=(.git/subtree-cache/*)
    assert_equals "$options_hash" "$(basename "${caches[0]%-*}")"
} >&"$_OUT" 2>&1

# Share the cache between worktrees, which share the refs that keep it
test_cache_shared_by_worktrees() {
    __test.create_history repo 6 || fail
    cd repo || fail
    __test.split >/dev/null || fail
    git worktree add -q ../other || fail
    cd ../other || fail
    assert_equals 0 "$(__test.count_processed)"
    assert "__test.check_same_as_full"
} >&"$_OUT" 2>&1

# Find the same cache under any locale
test_cache_key_ignores_locale() {
    local locale=''
    locale="$(locale -a 2>/dev/null | grep -im1 '^en_us\.utf-\?8$')"
    # Pass where the locale isn't installed
    [[ -n "$locale" ]] || return 0
    __test.create_history repo 6 || fail
    cd repo || fail
    git st split -q --prefix=lib --rejoin >/dev/null 2>&1 || fail
    __test.commit lib/after || fail
    __test.split >/dev/null || fail
    assert_equals 0 "$(LC_ALL="$locale" __test.count_processed)"
} >&"$_OUT" 2>&1
