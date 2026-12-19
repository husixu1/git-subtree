#!/bin/bash
# Test GPG signing: ported from git's t7900-subtree.sh.
# shellcheck disable=SC2317,SC2329 # functions called by bash_unit
# shellcheck disable=SC2030,SC2031,SC2034 # variables of subshells and tests

source prelude.sh

# Make the sandbox, and a key without passphrase for the committer.
setup_suite() {
    __test.setup_sandbox
    command -v gpg >/dev/null || return 0
    export GNUPGHOME="$TEST_DIR/gnupg"
    mkdir -m 700 "$GNUPGHOME"
    gpg --batch --quiet --passphrase '' --quick-generate-key \
        "$GIT_COMMITTER_NAME <$GIT_COMMITTER_EMAIL>" default default never
}

# Stop the agent of the key, then remove the sandbox.
teardown_suite() {
    ! command -v gpgconf >/dev/null || gpgconf --kill gpg-agent
    rm -rf "${TEST_DIR:?}"
}

# Add subproj with GPG signing using -S flag
test_add_subproj_with_gpg_signing_using_s_flag() {
    command -v gpg >/dev/null || return 0
    local test_count=67
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" -S FETCH_HEAD || exit 1
        git verify-commit HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Add 'sub dir/' from commit '$(git rev-parse FETCH_HEAD)'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add subproj with GPG signing using --gpg-sign flag
test_add_subproj_with_gpg_signing_using_gpg_sign_flag() {
    command -v gpg >/dev/null || return 0
    local test_count=68
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" --gpg-sign FETCH_HEAD || exit 1
        git verify-commit HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Add 'sub dir/' from commit '$(git rev-parse FETCH_HEAD)'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add subproj with GPG signing using specific key ID
test_add_subproj_with_gpg_signing_using_specific_key_id() {
    command -v gpg >/dev/null || return 0
    local test_count=69
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" -S"$GIT_COMMITTER_EMAIL" \
            FETCH_HEAD || exit 1
        git verify-commit HEAD || exit 1
        test "$(__test.last_commit_subject)" = \
            "Add 'sub dir/' from commit '$(git rev-parse FETCH_HEAD)'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Merge with GPG signing
test_merge_with_gpg_signing() {
    command -v gpg >/dev/null || return 0
    local test_count=70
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
        git subtree merge --prefix="sub dir" -S FETCH_HEAD || exit 1
        git verify-commit HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Split with GPG signing and --rejoin
test_split_with_gpg_signing_and_rejoin() {
    command -v gpg >/dev/null || return 0
    local test_count=71
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" FETCH_HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count" "sub dir/main-sub1" || fail
    (
        cd "$test_count" || exit 1
        git subtree split --prefix="sub dir" --rejoin -S || exit 1
        git verify-commit HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Add with --squash and GPG signing
test_add_with_squash_and_gpg_signing() {
    command -v gpg >/dev/null || return 0
    local test_count=72
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git fetch ./"sub proj" HEAD || exit 1
        git subtree add --prefix="sub dir" --squash -S FETCH_HEAD || exit 1
        git verify-commit HEAD || exit 1
        # With --squash, the commit subject should reference the squash commit
        # (first parent of merge)
        squash_commit=$(git rev-parse HEAD^2) || exit 1
        test "$(__test.last_commit_subject)" = \
            "Merge commit '$squash_commit' as 'sub dir'" || exit 1
    ) || fail
} >&"$_OUT" 2>&1

# Pull with GPG signing
test_pull_with_gpg_signing() {
    command -v gpg >/dev/null || return 0
    local test_count=73
    __test.create_repo "$test_count" || fail
    __test.create_repo "$test_count/sub proj" || fail
    __test.create_commit "$test_count" main1 || fail
    __test.create_commit "$test_count/sub proj" sub1 || fail
    (
        cd "$test_count" || exit 1
        git subtree add --prefix="sub dir" ./"sub proj" HEAD || exit 1
    ) || fail
    __test.create_commit "$test_count/sub proj" sub2 || fail
    (
        cd "$test_count" || exit 1
        git subtree pull --prefix="sub dir" -S ./"sub proj" HEAD || exit 1
        git verify-commit HEAD || exit 1
    ) || fail
} >&"$_OUT" 2>&1
