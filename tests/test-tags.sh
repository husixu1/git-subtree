#!/bin/bash
# Test the tags of subtrees: push, pull and fetch with --tags.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Make the sandbox, and a key without passphrase to sign with.
setup_suite() {
    __test.setup_sandbox
    ssh-keygen -q -t ed25519 -N '' -f "$TEST_DIR/key" || return 0
    printf '* %s\n' "$(<"$TEST_DIR/key.pub")" >"$TEST_DIR/signers"
    git config --global gpg.format ssh
    git config --global user.signingKey "$TEST_DIR/key"
    git config --global gpg.ssh.allowedSignersFile "$TEST_DIR/signers"
}

# Commit a file, with the message as its content.
# $1: file
# $2: message
__test.change() {
    mkdir -p "$(dirname "$1")" || return 1
    printf '%s\n' "$2" >"$1" || return 1
    git add -- "$1" || return 1
    __test.tick
    git commit -q -m "$2"
}

# Create the repository up.git of a library with the commits s1 to s3 and the
# tags v1, v2 and v3, where v2 has no tag object, its working repository sub,
# and main, with the library of v1 in a directory and a tag v1 of its own.
# Change to main.
# $1 (optional): option of the add
# $2 (optional): directory, lib by default
__test.create_project() {
    git init -q --bare up.git || return 1
    git init -q --bare origin.git || return 1
    git init -q sub || return 1
    local i=''
    for i in 1 2 3; do
        (cd sub && __test.change a "s$i") || return 1
        [[ $i -eq 2 ]] || git -C sub tag -a -m "Library $i"$'\n\nNotes' \
            "v$i" || return 1
        [[ $i -ne 2 ]] || git -C sub tag v2 || return 1
    done
    git -C sub push -q ../up.git main v1 v2 v3 || return 1
    git init -q main || return 1
    cd main || return 1
    __test.change m m1 || return 1
    git tag v1 || return 1
    git remote add origin ../origin.git || return 1
    # shellcheck disable=SC2086 # leave an empty option out
    git subtree add -q $1 -P "${2:-lib}" ../up.git v1
}

# Print the tags of a repository with their ids and commits.
# $1: repository
# $2 (optional): pattern of the names
__test.list_tags() {
    git -C "$1" for-each-ref "refs/tags/$2" \
        --format='%(refname:strip=2) %(objectname) %(*objectname)'
}

# Fetch without --tags like git fetch, but never make tags
test_fetch() {
    __test.create_project --detached || fail
    git subtree fetch -P lib ../up.git main || fail
    assert_equals "$(git -C ../sub rev-parse main)" \
        "$(git rev-parse FETCH_HEAD)"
    git remote add st/lib ../up.git || fail
    git subtree fetch -P lib st/lib || fail
    assert_equals "$(git -C ../sub rev-parse main)" \
        "$(git rev-parse refs/remotes/st/lib/main)"
    assert_equals v1 "$(git tag)"
    # Work before the add too
    git subtree fetch -P other ../up.git main || fail
} >&"$_OUT" 2>&1

# Fetch tags onto the oldest commits of main that split into theirs, and only
# list those that main skipped or doesn't have yet
test_fetch_tags() {
    local add='' output=''
    __test.create_project --detached || fail
    add="$(git rev-parse HEAD)" || fail
    __test.change m m2 || fail
    output="$(git subtree fetch --tags -P lib ../up.git 2>&1)" || fail
    assert_matches "splits into these tags of '../up.git': v2 v3" "$output"
    assert_equals $'lib/v1\nv1' "$(git tag)"
    assert_equals "$add" "$(git rev-parse 'lib/v1^{commit}')"
    assert_equals $'Library 1\n\nNotes' \
        "$(git tag -l --format='%(contents)' lib/v1)"
    assert_equals lib/v1 "$(git tag -l --format='%(tag)' lib/v1)"
    # Pull v3, which skips v2
    output="$(git subtree pull --tags --detached -P lib ../up.git v3 2>&1)" ||
        fail
    assert_matches "splits into these tags of '../up.git': v2" "$output"
    assert_equals "$(git rev-parse HEAD)" \
        "$(git rev-parse 'lib/v3^{commit}')"
    assert_equals $'lib/v1\nlib/v3\nv1' "$(git tag)"
} >&"$_OUT" 2>&1

# Fetch tags after merges with the history of the library, and squashed ones
test_fetch_tags_after_merges() {
    local option=''
    for option in --no-detached --squash; do
        mkdir -- "x$option" || fail
        cd -- "x$option" || fail
        __test.create_project "$option" || fail
        git subtree pull --tags "$option" -P lib ../up.git v2 || fail
        assert_equals "$(git rev-parse HEAD)" "$(git rev-parse lib/v2)"
        assert_equals "$(git rev-parse HEAD^)" \
            "$(git rev-parse 'lib/v1^{commit}')"
        # Do nothing the second time, where the squash exits early
        git subtree pull --tags "$option" -P lib ../up.git v2 || fail
        assert_equals $'lib/v1\nlib/v2\nv1' "$(git tag)"
        cd ../.. || fail
    done
} >&"$_OUT" 2>&1

# Push tags of both kinds under their own names, and keep the history of the
# library out of the remote of main
test_push_tags() {
    local first='' second=''
    __test.create_project --detached || fail
    __test.change lib/a c1 || fail
    git tag lib/v4 || fail
    first="$(git subtree split -q -P lib)" || fail
    __test.change lib/a c2 || fail
    git tag -a -m 'Five' lib/v5 || fail
    # Tag a commit that doesn't change the library
    __test.change m m2 || fail
    git tag lib/v5.1 || fail
    second="$(git subtree split -q -P lib)" || fail
    git subtree push -P lib ../up.git next || fail
    assert_equals $'v1\nv2\nv3' "$(git -C ../up.git tag)" "without --tags"
    git subtree push -P lib --tags ../up.git next || fail
    assert_equals "v4 $first " "$(__test.list_tags ../up.git v4)"
    assert_equals "v5.1 $second " "$(__test.list_tags ../up.git v5.1)"
    assert_equals "$second" "$(git -C ../up.git rev-parse 'v5^{commit}')"
    assert_equals 'v5 Five' "$(git -C ../up.git tag -l \
        --format='%(tag) %(contents:subject)' v5)"
    git -C ../up.git fsck --strict || fail
    # Skip them the second time
    assert_not_matches 'new tag|rejected' \
        "$(git subtree push -P lib --tags ../up.git next 2>&1)"
    git push -q origin main --tags || fail
    assert_equals "$(git rev-list --count main)" \
        "$(git -C ../origin.git rev-list --count --all)"
} >&"$_OUT" 2>&1

# Give a tag its old hash again on the way back
test_tag_round_trip() {
    local original=''
    __test.create_project --detached || fail
    original="$(__test.list_tags ../up.git v1)" || fail
    git subtree fetch --tags -P lib ../up.git || fail
    git -C ../up.git tag -d v1 || fail
    git subtree push --tags -P lib ../up.git next || fail
    assert_equals "$original" "$(__test.list_tags ../up.git v1)"
    # The same from a clone, which gets the tags from the remote of main
    git push -q origin main --tags || fail
    git -C ../up.git tag -d v1 || fail
    git clone -q ../origin.git ../clone || fail
    cd ../clone || fail
    git subtree push --tags -P lib ../up.git next || fail
    assert_equals "$original" "$(__test.list_tags ../up.git v1)"
} >&"$_OUT" 2>&1

# Push nothing at all if a tag is there on another commit, also with a forced
# branch
test_push_moved_tag() {
    local before='' output=''
    __test.create_project --detached || fail
    __test.change lib/a c1 || fail
    git tag lib/v2 || fail
    git tag lib/v4 || fail
    before="$(git -C ../up.git for-each-ref)" || fail
    ! output="$(git subtree push --tags -P lib ../up.git +main 2>&1)" ||
        fail
    assert_matches "tags on other commits: v2" "$output"
    assert_equals "$before" "$(git -C ../up.git for-each-ref)"
} >&"$_OUT" 2>&1

# Refuse to move a tag of main on fetch, except with --force
test_fetch_moved_tag() {
    local add='' output=''
    __test.create_project --detached || fail
    add="$(git rev-parse HEAD)" || fail
    __test.change lib/a c1 || fail
    git tag lib/v1 || fail
    ! output="$(git subtree fetch --tags -P lib ../up.git 2>&1)" || fail
    assert_matches "exist on other commits: lib/v1" "$output"
    assert_equals "$(git rev-parse HEAD)" "$(git rev-parse lib/v1)"
    git subtree fetch --tags --force -P lib ../up.git || fail
    assert_equals "$add" "$(git rev-parse 'lib/v1^{commit}')"
    # Leave a tag on a later commit with the same library
    git reset -q --hard "$add" || fail
    __test.change m m2 || fail
    git tag -f lib/v1 || fail
    git subtree fetch --tags -P lib ../up.git || fail
    assert_equals "$(git rev-parse HEAD)" "$(git rev-parse lib/v1)"
} >&"$_OUT" 2>&1

# Leave tags on commits that a rebase replaced here, with a warning
test_push_tags_after_rebase() {
    local output=''
    __test.create_project --detached || fail
    __test.change lib/a c1 || fail
    git tag lib/v4 || fail
    git commit -q --amend -m reworded || fail
    output="$(git subtree push --tags -P lib ../up.git next 2>&1)" || fail
    assert_matches "stay here: lib/v4" "$output"
    assert_equals "" "$(git -C ../up.git tag -l v4)"
} >&"$_OUT" 2>&1

# Refuse signed tags on push, or sign them again, and drop the signature on
# fetch. Pass without ssh-keygen.
test_signed_tags() {
    [[ -f "$TEST_DIR/key" ]] || return 0
    local before='' output=''
    __test.create_project --detached || fail
    __test.change lib/a c1 || fail
    git tag -s -m $'Four\n\nNotes' lib/v4 || fail
    # Have the name in main too
    git tag v4 HEAD^ || fail
    before="$(git -C ../up.git for-each-ref)" || fail
    ! output="$(git subtree push --tags -P lib ../up.git next 2>&1)" || fail
    assert_matches "use --sign-tags" "$output"
    assert_equals "$before" "$(git -C ../up.git for-each-ref)"
    git subtree push --tags --sign-tags -P lib ../up.git next || fail
    git -C ../up.git verify-tag v4 || fail
    assert_equals "v4 $(git tag -l --format='%(taggerdate:raw)' lib/v4)" \
        "$(git -C ../up.git tag -l --format='%(tag) %(taggerdate:raw)' v4)"
    assert_equals $'Four\n\nNotes' "$(git -C ../up.git tag -l \
        --format=$'%(contents:subject)\n\n%(contents:body)' v4)"
    assert_equals "$(git subtree split -q -P lib)" \
        "$(git -C ../up.git rev-parse 'v4^{commit}')"
    assert_equals "$(git rev-parse HEAD^)" "$(git rev-parse v4)"
    # Skip the tag now, although its hash differs
    git subtree push --tags -P lib ../up.git next || fail
    # Bring it back without the signature
    git tag -d lib/v4 || fail
    output="$(git subtree fetch --tags -P lib ../up.git 2>&1)" || fail
    assert_matches "lost their signatures.*: lib/v4" "$output"
    assert_equals $'Four\n\nNotes' \
        "$(git tag -l --format='%(contents)' lib/v4)"
    git subtree push --tags -P lib ../up.git next || fail
} >&"$_OUT" 2>&1

# Say what to do after a pull that stops at conflicts
test_pull_tags_with_conflict() {
    local output=''
    __test.create_project --detached || fail
    __test.change lib/a c1 || fail
    ! output="$(git subtree pull --detached --tags -P lib ../up.git v3 \
        2>&1)" || fail
    assert_matches "no tags fetched.*git subtree fetch --tags" "$output"
    assert_equals v1 "$(git tag)"
} >&"$_OUT" 2>&1

# Encode a directory that can't be in the name of a tag, and put the text of
# subtree.tagPrefix before it
test_tag_prefix() {
    local name='' dir='' expected=''
    while IFS='|' read -r name dir expected; do
        mkdir "$name" || fail
        cd "$name" || fail
        __test.create_project --detached "$dir" || fail
        [[ "$name" != config ]] || git config subtree.tagPrefix st/ || fail
        git subtree fetch --tags -P "$dir" ../up.git || fail
        assert_equals "$expected"$'\nv1' "$(git tag)" "$dir"
        git -C ../up.git tag -d v1 || fail
        git subtree push --tags -P "$dir" ../up.git next || fail
        assert_equals $'v1\nv2\nv3' "$(git -C ../up.git tag)" "$dir"
        cd ../.. || fail
    done <<'END'
blank|sub dir|sub%20dir/v1
dots|a/.vim..x|a/%2Evim.%2Ex/v1
lock|a.lock/b%|a%2Elock/b%25/v1
config|lib|st/lib/v1
END
    cd config/main || fail
    git config subtree.tagPrefix 'a b' || fail
    __test.must_fail git subtree fetch --tags -P lib ../up.git || fail
} >&"$_OUT" 2>&1

# Leave the tags of a subtree inside the directory of another one out
test_push_tags_of_nested_subtree() {
    local output=''
    __test.create_project --detached || fail
    git subtree add -q --detached -P lib/sub ../up.git v1 || fail
    git tag lib/sub/v9 || fail
    git tag lib/new/v9 || fail
    output="$(git subtree push --tags -P lib ../up.git next 2>&1)" || fail
    assert_matches "skipping tag 'lib/sub/v9', which is of 'lib/sub'" \
        "$output"
    assert_equals $'new/v9\nv1\nv2\nv3' "$(git -C ../up.git tag)"
} >&"$_OUT" 2>&1

# Find the split commits of commits before a rejoin too
test_tags_before_rejoin() {
    local first='' second=''
    __test.create_project --no-detached || fail
    __test.change lib/a c1 || fail
    git tag lib/v4 || fail
    first="$(git subtree split -q -P lib)" || fail
    git subtree split -q -P lib --rejoin || fail
    __test.change lib/a c2 || fail
    git tag lib/v5 || fail
    second="$(git subtree split -q -P lib)" || fail
    git subtree split -q -P lib --rejoin || fail
    git subtree push --tags -P lib ../up.git next || fail
    assert_equals "v4 $first " "$(__test.list_tags ../up.git v4)"
    assert_equals "v5 $second " "$(__test.list_tags ../up.git v5)"
    git tag -d lib/v4 lib/v5 || fail
    git subtree fetch --tags -P lib ../up.git || fail
    assert_equals c1 "$(git log -1 --format=%s lib/v4)"
    assert_equals c2 "$(git log -1 --format=%s lib/v5)"
    assert_equals "Add 'lib/' from commit" \
        "$(git log -1 --format=%s lib/v1 | cut -c1-22)"
} >&"$_OUT" 2>&1

# Skip tags of tags, and of commits without the directory
test_push_odd_tags() {
    local output=''
    __test.create_project --detached || fail
    git tag lib/old HEAD^ || fail
    git tag -a -m one lib/one || fail
    git tag -a -m two lib/two lib/one || fail
    git tag lib/tree 'HEAD^{tree}' || fail
    output="$(git subtree push --tags -P lib ../up.git next 2>&1)" || fail
    assert_matches "skipping tag 'lib/old'" "$output"
    assert_matches "skipping tag 'lib/two'" "$output"
    assert_equals $'one\nv1\nv2\nv3' "$(git -C ../up.git tag)"
} >&"$_OUT" 2>&1

# Bring the tag of an empty commit over, whose commit here has no directory
test_tag_of_empty_commit() {
    git init -q lib || fail
    git -C lib commit -q --allow-empty -m init || fail
    git -C lib tag v0 || fail
    (cd lib && __test.change a s1) || fail
    git init -q --bare up.git || fail
    git init -q main || fail
    cd main || fail
    __test.change m m1 || fail
    git fetch -q ../lib main || fail
    git commit -q --allow-empty -m init || fail
    git subtree seal -P lib FETCH_HEAD^ || fail
    __test.change m m2 || fail
    __test.change lib/a s1 || fail
    git subtree seal -P lib FETCH_HEAD || fail
    git subtree fetch --tags -P lib ../lib || fail
    assert_equals init "$(git log -1 --format=%s lib/v0)"
    git subtree push --tags -P lib ../up.git main || fail
    assert_equals "$(__test.list_tags ../lib)" "$(__test.list_tags ../up.git)"
} >&"$_OUT" 2>&1

# Take the options only where they make sense
test_tag_options() {
    __test.create_project --detached || fail
    __test.wrong_flag git subtree split -P lib --tags || fail
    __test.wrong_flag git subtree merge -P lib --tags HEAD || fail
    __test.wrong_flag git subtree add -P x --tags ../up.git main || fail
    __test.wrong_flag git subtree pull -P lib --sign-tags ../up.git main ||
        fail
    __test.wrong_flag git subtree pull -P lib --force ../up.git main || fail
    __test.must_fail git subtree push -P lib --sign-tags ../up.git x || fail
} >&"$_OUT" 2>&1
