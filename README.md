# git-subtree

`git-subtree.sh` is git's `git subtree` (from `contrib/subtree`, git 2.54), rewritten in bash. It
behaves like the original: same commands, options, messages and commits, checked with git's own
tests, which `tests/` holds as bash_unit tests. Only the code differs, and `split` is faster (about a
third on a history of 400 commits).

Install it as `git-subtree` in git's exec path (`git --exec-path`), or anywhere git finds it, and run
it as `git subtree`. It needs bash and git; it sources git's `git-sh-setup`.

```sh
tests/bash_unit tests/test-*.sh    # from this directory; needs git, optionally gpg
```

## Overview

A subtree is a directory of the main repository (the *prefix*) whose history can also live as a
repository of its own. `add`, `merge` and `pull` bring the other history in; `split` and `push`
extract the history of the directory as commits of that other repository.

```mermaid
flowchart LR
    sub[(subtree repository)] -- "add / merge / pull<br>(merge -Xsubtree)" --> main[(main repository<br>prefix/)]
    main -- "split / push<br>(rewrite history)" --> sub
```

The commits that `git subtree` makes carry trailers, which later runs read to find where they left
off:

| Commit | Subject | `git-subtree-dir` | `git-subtree-mainline` | `git-subtree-split` |
|---|---|---|---|---|
| add | `Add 'dir/' from commit '<split>'` | yes | the main commit before | the subtree commit |
| squash | `Squashed 'dir/' content from commit <split>` | yes | no | the subtree commit |
| rejoin | `Split 'dir/' into commit '<split>'` | yes | the main commit before | the split commit |

## Code layout

| Section | Functions | Role |
|---|---|---|
| Log | `gst.inf`, `gst.wrn`, `gst.err`, `gst.crt`, `gst.dbg`, `gst.__progress` | output; `gst.crt` prints and exits 1, like `die` |
| Main | `gst.main` | parses the options, checks the prefix, runs `gst.<command>` |
| Helpers | `gst.__cache_*`, `gst.__find_*`, `gst.__copy_*`, `gst.__*_msg`, ... | the cache, the trailers, the commits |
| Commands | `gst.add`, `gst.merge`, `gst.split`, `gst.pull`, `gst.push` | one per command |

Global state: the options (`arg_*`), `dir` (the prefix without a trailing slash), `cachedir`, and
`indent`, the depth of calls for `--debug`.

## Option parsing

`gst.main` lets `git rev-parse --parseopt` normalize the arguments, against the spec in `spec`. It
prints `set -- <args>` (or the usage and an `exit`), which `eval` runs. The arguments are read twice:
first only for the command and `--rejoin`, which decide the options allowed, then for real.

```mermaid
flowchart LR
    A["args"] --> B["parseopt<br>eval set --"] --> C["pass 1:<br>command, --rejoin"] --> D["allowed:<br>split / addmerge"]
    D --> E["pass 2:<br>gst.__set_option"] --> F["check prefix"] --> G["gst.(command)"]
    E -- option of another command --> X[["die"]]
```

`gst.__set_option <commands> [<variable> [<value>]]` checks that the command takes the option and
sets it. It exists only while parsing. `split` and `push` take the options of `add` and `merge` too
with `--rejoin`, as they then add or merge.

## add

```mermaid
flowchart LR
    A["commit, or<br>repository + ref"] -- fetch --> B["FETCH_HEAD"]
    A --> C["read-tree --prefix<br>checkout, write-tree"]
    B --> C
    C --> D{"--squash?"}
    D -- no --> E["commit-tree<br>parents: HEAD, commit<br>add message + trailers"]
    D -- yes --> F["squash commit<br>of the subtree"] --> G["commit-tree<br>parents: HEAD, squash"]
    E --> H["git reset"]
    G --> H
```

```mermaid
gitGraph
    commit id: "m1"
    branch subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    merge subtree id: "Add 'lib/'"
```

(The graphs draw the subtree's history as a branch; it is an unrelated history.)

With `--squash`, the second parent is instead a single *squash* commit with the tree of the subtree
and no history: `Squashed 'lib/' content from commit s2`. `gst.__new_squash_commit` makes it; a later
squash has the previous one as its parent, so the squashes form a history of their own.

## merge and pull

`pull` fetches a ref and merges `FETCH_HEAD`. `merge` runs `git merge --no-ff -Xsubtree=<prefix>`,
which maps the root of the other history to the prefix. With `--squash` it first makes a squash on
top of the last one, which `gst.__find_latest_squash` finds, and merges that.

```mermaid
flowchart LR
    A["commit"] --> B{"--squash?"}
    B -- no --> M["git merge -Xsubtree"]
    B -- yes --> C["find latest squash<br>old squash, old split"] --> D{"same commit?"}
    D -- yes --> Z[["done: already at it"]]
    D -- no --> E["new squash<br>parent: old squash"] --> M
```

`gst.__find_latest_squash` reads `git log --grep=git-subtree-dir` of HEAD, newest first, and stops
at the first commit with a split trailer. For a rejoin it takes the second parent, the split commit
that the rejoin merged, as if it were a squash.

## split

`split` rewrites the history of the main repository into one of the subtree only: each commit that
changes the prefix becomes a commit whose tree is the tree of the prefix. Commits that don't change
it are skipped by mapping them to their parent's split commit.

```mermaid
flowchart LR
    A["commit to split"] --> B["cache setup"]
    B --> C["--onto: map its<br>commits to themselves"]
    C --> D["find existing splits:<br>cache them, exclude<br>history before"]
    D --> E["rev-list --topo-order<br>--reverse --parents"]
    E --> F["process each commit"] --> G["latest_new"]
    G --> H{"--rejoin?"}
    H -- yes --> I["add or merge it back<br>rejoin message"]
    H -- no --> J
    I --> J{"--branch?"} -- yes --> K["update-ref,<br>only fast-forward"]
    J --> L["print latest_new"]
    K --> L
```

### The cache

The mapping from main commits to split commits lives in files of `$GIT_DIR/subtree-cache/<pid>/`:
one file per commit, holding its split commit, plus `latest_old` and `latest_new` (the last main
commit split, and its split commit) and `notree/<commit>` for commits without the prefix. Within a
run, `split_trees` also keeps the trees of the split commits in memory, so that git is asked only for
the trees of other commits.

`gst.__find_existing_splits` fills the cache from the trailers of earlier runs before the walk:

```mermaid
flowchart LR
    A["git log --grep<br>git-subtree-dir"] --> B{"trailers"}
    B -- "split only (squash)" --> C["cache: squash → split"]
    B -- "mainline + split<br>(add, rejoin)" --> D["cache: mainline → split<br>split → split"]
    D --> E["exclude ^mainline^<br>and ^split^ from rev-list"]
```

With `--ignore-joins` only adds count, so the history after a rejoin is split again.

### Processing a commit

`gst.__process_split_commit` runs for each commit that rev-list gives, oldest first. A parent that
rev-list gave later, or not at all, is processed first, recursively (`gst.__check_parents`).

```mermaid
flowchart LR
    A["commit"] --> B{"cached?"}
    B -- yes --> Z[["skip"]]
    B -- no --> C["process uncached<br>parents first"] --> D["split commits<br>of the parents"]
    D --> E{"prefix in the<br>commit?"}
    E -- no --> F["notree; map to itself<br>if it has split parents"]
    E -- yes --> G["copy or skip"] --> H["cache it<br>latest_old, latest_new"]
```

`gst.__copy_or_skip` decides whether the commit needs a commit of its own in the split history:

```mermaid
flowchart LR
    A["tree of the prefix,<br>split parents"] --> B{"a parent with<br>the same tree?"}
    B -- no --> C["copy: commit-tree<br>with author, date,<br>message of the commit"]
    B -- yes --> D{"another parent with<br>commits it lacks, or<br>two unrelated ones?"}
    D -- yes --> C
    D -- no --> E["reuse that parent"]
```

A copy keeps the author, committer, dates and message of the original (`--annotate` puts a prefix
before the message), so splitting the same history again gives the same commits.

```mermaid
gitGraph
    commit id: "Add 'lib/'"
    commit id: "change lib"
    commit id: "change main"
    commit id: "change lib 2"
```

becomes, in the split history, `s1, s2, change lib, change lib 2`: the add maps to the subtree commit
it added, `change main` maps to its parent's split commit, and the others are copied.

### Rejoin

`--rejoin` merges the split history back into HEAD, with a rejoin message that carries the trailers,
so that the next split starts from there. It is an add the first time (no squash found), else a merge.

```mermaid
gitGraph
    commit id: "m1"
    branch subtree
    commit id: "s1"
    checkout main
    merge subtree id: "Add 'lib/'"
    commit id: "change lib"
    checkout subtree
    commit id: "change lib (split)"
    checkout main
    merge subtree id: "Split 'lib/'"
```

## push

`push <repository> [+][<commit>:]<branch>` splits the commit (HEAD by default) and pushes the result:
`git push <repository> <split>:refs/heads/<branch>`.

## Kept from the original

For identical behavior, these stay as the original has them: `read` without `-r` (a backslash in a
commit message escapes the next character), the word splitting of `-S<key>` and `--onto`, the cache
directory that is never removed, and the errors of `gst.__find_latest_squash` in a rejoin, which stop
only its subshell.
