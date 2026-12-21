# About

A *subtree* is a directory of a repository whose history can also live as a repository of its own.
`git subtree` moves history between the two: it brings another project's history into a directory,
and turns the history of a directory into the commits of a repository of its own. Unlike submodules,
the files are part of the main repository: a clone has them, and nobody needs to know about the
subtree but those who sync it.

It fits when you want to:

- **Publish a subdirectory of a private repository**, e.g. a library, documentation or examples that
  you develop together with private code. `split` or `push` turns the history of the directory into
  a history of its own, which you can publish while the rest stays private.
- **Bring another project in and maintain it there**, e.g. a vendored library that you patch. `add`
  brings its history into a directory, `pull` merges its updates, and `push` sends your changes back
  upstream.
- **Extract a directory into a new repository**, with its history, when a part of a project outgrows
  it.

This version is `git-subtree.sh` of git's `contrib/subtree` (git 2.54), rewritten in bash. It gives
the same commands, options, messages and commits, checked with git's own tests, which `tests/` holds
as bash_unit tests. It adds:

- **An incremental split.** A cache of earlier splits makes a split process only the commits since,
  with the result of a full split: 0.15 s instead of 8 s for 400 commits. It survives rebases, and
  needs neither `--rejoin` nor new commits in the main history. It does automatically what
  `--graft-parent`, a patch from a Stack Overflow answer of 2013, did by hand.
- **Detached subtrees** (`--detached`): `add`, `merge` and `pull` without merge commits. The main
  history stays linear and free of the other project's history, and `split` still gives the same
  result, on every clone.
- **Conveniences:** `split --branch --force` moves the branch also where it doesn't fast-forward, e.g.
  after a reset; `push` forces with a `+` before the refspec, which the original takes but drops;
  `drop-cache` removes the cache; `unpack` restores the commits of detached subtrees.

# Usage

Install `git-subtree.sh` as `git-subtree` in git's exec path (`git --exec-path`), or under any other
name `git-<name>` on your `PATH`, and run it as `git subtree` (or `git <name>`). A copy under another
name leaves git's own version in place. It needs bash, git and coreutils; detached merges need git
2.38 or newer.

## Publish a subdirectory

```sh
# Split the history of docs/ into the branch docs-public, and push that
git subtree split --prefix=docs --branch=docs-public
git push public docs-public:main

# Or split and push in one step
git subtree push --prefix=docs public main
```

Each split takes only the commits since the last one, from the cache. The split commits are the same
on every clone and every run, so the published history only grows. After you rewrite the main
history, e.g. with `git reset` or a rebase, the split history changes too: `--branch` then refuses to
move the branch back, unless you add `--force`, and the push needs a force-push
(`git subtree push --prefix=docs public +main`).

## Bring another project in, and maintain it

```sh
git subtree add  --prefix=vendor/lib https://example.com/lib.git v1.2   # once
git subtree pull --prefix=vendor/lib https://example.com/lib.git v1.3   # updates
git subtree push --prefix=vendor/lib https://example.com/lib.git my-fix # changes back
```

Commit your changes to `vendor/lib` like any others; `push` splits them out into commits on top of
the project's history. With `--squash`, `add` and `pull` bring in one commit instead of the
project's history; `--message` sets the message of the merge.

## Without merge commits

```sh
git subtree add  --detached --prefix=vendor/lib https://example.com/lib.git v1.2
git subtree pull --detached --prefix=vendor/lib https://example.com/lib.git v1.3
git config subtree.detached true      # the default for this repository; --no-detached overrides
```

A detached add or merge is a single-parent commit. Its message names the project's commit and
carries what a split needs of it, so `split` and `push` work on any clone, also a fresh one. On
conflicts, `pull` stops like `git merge --squash`: resolve them, `git add`, and `git commit`. Messages
above 10 MiB of objects are refused (`subtree.detachedPackLimit`). `--squash` and `split --rejoin`
don't work with detached subtrees. `git subtree unpack [--prefix=<prefix>]` restores the project's
commits by hand, `unpack --stdout <commit>` prints the objects of one as a pack. Git's own
`git subtree` doesn't understand detached commits.

Don't change the subtree in a detached commit, e.g. with `git commit --amend`: commit changes
separately. `split`, `push`, `pull` and `merge` stop when they find one that was changed. If the change
is intended, or a rebase made it, renew the commit:

```sh
git subtree seal                                    # the last commit
git rebase --exec 'git subtree seal' <commit>^      # all since <commit>
git subtree split --prefix=vendor/lib --allow-modified   # or accept it, e.g. if it is published
```

## The cache

The cache lives in `.git/subtree-cache/`. A ref per cache, `refs/subtree-cache/<name>`, keeps the
split commits from git's gc in its reflog, for 30 days after the last split by default; `git log
--all` doesn't show them.

```sh
git config 'gc.refs/subtree-cache/*.reflogExpireUnreachable' never   # keep them for good
git subtree drop-cache [--prefix=<prefix>]                           # remove the cache
git subtree split --prefix=docs --no-cache                           # split all again
```

## Options

| Option | Commands | Effect |
|---|---|---|
| `-P`, `--prefix=<prefix>` | all | the directory of the subtree |
| `-q`, `--quiet`, `-d`, `--debug` | all | less or more output |
| `-S[<key-id>]`, `--gpg-sign[=<key-id>]` | all | sign the commits it makes |
| `-b`, `--branch=<branch>` | split | create or update a branch with the split history |
| `-f`, `--force` | split | move `--branch` also where it doesn't fast-forward |
| `--onto=<commit>` | split | continue a history imported without `add` |
| `--annotate=<text>` | split | put text before the messages of split commits |
| `--rejoin`, `--ignore-joins` | split | merge the split back; ignore earlier rejoins |
| `--no-cache` | split | rebuild the cache |
| `--allow-modified` | split | accept detached commits whose subtree was changed |
| `--squash` | add, merge, pull | bring in one commit instead of the history |
| `-m`, `--message=<message>` | add, merge, pull | the message of the merge |
| `--detached` | add, merge, pull | no merge commit (default: `subtree.detached`) |
| `--stdout` | unpack | print the pack of a detached commit |

To run the tests, from this directory: `tests/bash_unit tests/test-*.sh` (needs git, optionally gpg).

# How it works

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
| Main | `gst.__normalize_args`, `gst.parse_args`, `gst.main` | read the options into a dict, check the prefix, run `gst.<command>` |
| Helpers | `gst.__cache_*`, `gst.__find_*`, `gst.__copy_*`, `gst.__*_msg`, ... | the cache, the trailers, the commits |
| Detached | `gst.__write_pack_block`, `gst.__print_pack`, `gst.__find_virtual_parents`, `gst.__restore_virtual_parents`, `gst.__update_shallow`, ... | packs in messages, virtual parents, shallow marks |
| Commands | `gst.add`, `gst.merge`, `gst.split`, `gst.pull`, `gst.push`, `gst.unpack` | one per command |

The options live in one dict, `opts` of `gst.main`, with `dir` (the prefix without a trailing slash).
Commands get its name as their first argument, helpers the values they need, or its name where they
need several. Global state is only for the log: `log_quiet`, `log_debug`, and `indent`, the depth of
calls for `--debug`.

## Option parsing

`gst.__normalize_args` lets `git rev-parse --parseopt` normalize the arguments, against the spec in
`spec`. It prints `set -- <args>` (or the usage and an `exit`), which `eval` runs. `gst.parse_args`
reads them twice into the dict: first only for the command and `--rejoin`, which decide the options
allowed, then for real. The dict's `count` says how many arguments that took; the rest go to the
command.

```mermaid
flowchart LR
    A["args"] --> B["parseopt<br>eval set --"] --> C["pass 1:<br>command, --rejoin"] --> D["allowed:<br>split / addmerge"]
    D --> E["pass 2:<br>gst.__set_option"] --> F["check prefix"] --> G["gst.(command)"]
    E -- option of another command --> X[["die"]]
```

`gst.__set_option <commands> [<key> [<value>]]` checks that the command takes the option and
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
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    merge subtree id: "Add 'lib/'"
```

With `--squash`, the second parent is instead a single *squash* commit with the tree of the subtree
and no history: `Squashed 'lib/' content from commit s2`. `gst.__new_squash_commit` makes it; a later
squash has the previous one as its parent, so the squashes form a history of their own.

```mermaid
gitGraph
    branch squashes
    checkout main
    commit id: "m1"
    checkout squashes
    commit id: "content from s2"
    checkout main
    merge squashes id: "Add 'lib/' (squash)"
```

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

A merge or a pull brings the new commits of the subtree history in, `s3` here, with a merge commit
of git's:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    merge subtree id: "Add 'lib/'"
    commit id: "m2"
    checkout subtree
    commit id: "s3"
    checkout main
    merge subtree id: "Merge s3"
```

With `--squash`, the main history gets only a squash of `s2..s3`, the child of the last squash:

```mermaid
gitGraph
    branch squashes
    checkout main
    commit id: "m1"
    checkout squashes
    commit id: "content from s2"
    checkout main
    merge squashes id: "Add 'lib/'"
    commit id: "m2"
    checkout squashes
    commit id: "changes from s2..s3"
    checkout main
    merge squashes id: "Merge squash"
```

`gst.__find_latest_squash` reads `git log --grep=git-subtree-dir` of HEAD, newest first, and stops
at the first commit with a split trailer. For a rejoin it takes the second parent, the split commit
that the rejoin merged, as if it were a squash.

## split

`split` rewrites the history of the main repository into one of the subtree only: each commit that
changes the prefix becomes a commit whose tree is the tree of the prefix. Commits that don't change
it are skipped by mapping them to their parent's split commit.

It runs in two phases. First it walks the history, and splits the commits that no earlier split did:

```mermaid
flowchart LR
    A["commit<br>to split"] --> C["--onto: map its<br>commits to<br>themselves"]
    C --> D["find existing<br>splits"] --> B["load the cache,<br>exclude its tips"]
    B --> E["rev-list"] --> F["process<br>each commit"]
```

Then it takes the split commit of the commit, and finishes:

```mermaid
flowchart LR
    G["split commit;<br>save the cache"] --> H{"--rejoin?"}
    H -- yes --> I["add or merge<br>it back"] --> J
    H -- no --> J{"--branch?"}
    J -- yes --> K["update-ref,<br>fast-forward"] --> L["print it"]
    J -- no --> L
```

### The cache

Each split commit depends only on its commit and the split commits of its parents. A mapping from
main commits to split commits, once made, is therefore valid for every later split with the same
options: it is keyed by commit hashes, which change when the history does. `split` keeps it in
memory (`split_cache`, and `split_notree` for commits without the prefix), and saves it for the next
split in `$GIT_DIR/subtree-cache/<options>-<mappings>/`:

| File | Content |
|---|---|
| `map` | `<commit> <split commit>`, one per line |
| `notree` | commits without the prefix |
| `tips` | the commits split so far that others don't contain, and that a branch or tag does |

The name holds two hashes of what changes the result: one of the prefix, `--annotate`, `-S`, `--onto`
and `--ignore-joins`, and one of the mappings from trailers in the history (see below). Other options
use another cache, and so does a history with another rejoin. Each subtree has its own caches. A ref
The reflog of a ref `refs/subtree-cache/<name>` keeps the last split commit from git's gc. The ref
itself points to the empty tree, so `git log --all` and graph tools don't show the split history, and
`git push --mirror` publishes only the ref. Each split adds two reflog entries: to the split commit,
and back to the empty tree.

- **Retention:** the entries expire like other unreachable reflog entries, after
  `gc.reflogExpireUnreachable` (30 days by default), counted from the last split. Set it for the cache
  alone with `git config 'gc.refs/subtree-cache/*.reflogExpireUnreachable' <time>`, e.g. `never`. After
  that, gc prunes the split commits, and the cache splits them again.
- **Dropping it:** `git reflog expire --expire-unreachable=now --all` then `git gc --prune=now` prunes
  the split commits; `git subtree drop-cache [--prefix=<prefix>]` also removes the caches of one
  subtree, or all, with their refs. Each cache records its prefix in a file `prefix`; with
  `--prefix`, caches of older versions, without that file, go too.

The cache follows git's own retention:

- When it loads, one `git cat-file --batch-check` drops the entries whose commit or split commit git
  pruned. That includes the commits a rebase replaced, once their reflog expires; their parents, if
  missing, are split again.
- When it saves, `git merge-base --independent` drops tips in the history of other tips, and
  `git for-each-ref --contains` those on no branch, tag or remote branch.
- After it saves, it removes caches with their refs: of the same options, all but the 3 newest others,
  as each rejoin or squash merge starts a new one; and any cache unused for 90 days, also the
  `subtree-cache/<pid>` directories that the original script left.

```mermaid
flowchart LR
    A["trailers,<br>options"] --> K["key"] --> L["load map,<br>notree, tips"]
    L --> V["drop entries<br>that git pruned"] --> R["rev-list rev<br>^tips ^boundaries"]
    R --> P["process only<br>new commits"] --> S["save map, notree,<br>tips + rev; ref"]
    S --> X["prune old<br>caches"]
```

Within a split, `split_trees` keeps the trees of the split commits, so that git is asked only for
the trees of other commits.

A split then lists only the commits since the tips of earlier splits, and takes the split commits of
their parents from the cache, as a full split would make them: the same commits, without `--rejoin`
and without new commits in the main history. After a rebase, the rewritten commits are new commits,
which split processes; the commits they rewrote stay in the cache unused. A fresh clone has no cache,
and its first split is a full one. `--no-cache` removes the cache of the options and splits all.

```mermaid
gitGraph
    commit id: "c1"
    commit id: "c2" tag: "tip of split 1"
    commit id: "c3"
    commit id: "c4" tag: "split 2"
```

Here split 2 processes only `c3` and `c4`, and builds their split commits on the cached one of `c2`.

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
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    merge subtree id: "Add 'lib/'"
    commit id: "change lib"
    commit id: "change main"
    commit id: "change lib 2"
    checkout subtree
    commit id: "change lib (split)"
    commit id: "change lib 2 (split)"
```

Splitting `change lib 2` gives the subtree history `s1, s2, change lib, change lib 2`: the add maps
to the subtree commit it added, `change main` maps to its parent's split commit, and the others are
copied.

### --onto

`--onto=<commit>` is for a subtree that came in without `add`, e.g. with `git merge -s subtree` or
`git read-tree --prefix`: its commits are in the history, but no trailer says so. `split` maps the
commits of `--onto` to themselves, so the merge reuses `s2`, which has the same tree, and the split
history continues the subtree's. Without it, `s1` and `s2` have no prefix and map to nothing, and the
split history starts over, with a copy of the merge as its root.

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2" tag: "--onto"
    checkout main
    merge subtree id: "merge -s subtree"
    commit id: "change lib"
    checkout subtree
    commit id: "change lib (split)"
```

### Rejoin

`--rejoin` merges the split history back into HEAD, with a rejoin message that carries the trailers,
so that the next split starts from there. It is an add the first time (no squash found), else a merge.

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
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
`git push <repository> <split>:refs/heads/<branch>`. The remote branch must be an ancestor of the
split commit, unless the refspec starts with `+`; with the cache, a push splits only the commits
since the last one.

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2" tag: "remote lib, before"
    checkout main
    merge subtree id: "Add 'lib/'"
    commit id: "change lib"
    commit id: "change main"
    checkout subtree
    commit id: "change lib (split)" tag: "remote lib, after"
```

## Detached subtrees

`add`, `merge` and `pull` with `--detached` (or `git config subtree.detached true`, overridden by
`--no-detached`) bring the subtree in without a merge commit. The subtree's history stays out of the
main history, which stays linear, also through rebases, which drop merge commits. `split` gives the
same split history as for merges, on every clone.

```mermaid
gitGraph
    commit id: "m1"
    commit id: "Add 'lib/' (detached)" tag: "parent s2 + pack"
    commit id: "change lib"
    commit id: "Merge 'lib/' (detached)" tag: "parent s3 + pack"
```

A merge parent gives split two things, which a detached commit carries in its message instead:

- **The link**: a trailer `git-subtree-parent: <commit>` names the subtree commit that it merged.
  `gst.__find_virtual_parents` reads them once per split, and `gst.__process_split_commit` adds them to
  the parents that rev-list gives, as *virtual parents*, mapped to themselves.
- **The objects** of that commit, which `commit-tree -p` and the tree comparison need. Its history isn't
  needed: the commit is marked shallow in `.git/shallow`, as in a `clone --depth`. The message carries
  the commit and the objects of its tree that the new tree lacks: after an add only the commit, about
  250 bytes; after a merge, also the files where local changes won. `git pack-objects` packs them, and
  base64 puts them between armor lines before the trailers:

```
Merge 'lib/' from commit '3f2a…'

-----BEGIN GIT SUBTREE PACK 284-----
UEFDSwAAAAIAAAABnQt4nJXLQQqDMBBA0X1OkX0pJJMxiVBKr5LMjChoIlHB4xfP0OX/8EA…
-----END GIT SUBTREE PACK-----

git-subtree-dir: lib
git-subtree-parent: 3f2a…
git-subtree-tree: 91bc…
```

The pack sits before the trailers, not in one: git parses trailers in time quadratic in their size,
13.8 s for 10 MB. The number in the BEGIN line is the length of the base64, which lets a script read
up to that line and hand the rest to `head -c`. Packs above `subtree.detachedPackLimit` (default
10 MiB) stop the command, with a hint to merge without `--detached`; above 1 MiB it warns. Up to that
size, everyday git commands stay under a second.

```mermaid
flowchart LR
    A["split"] --> B["find virtual<br>parents"] --> C{"missing?"}
    C -- yes --> D["unpack from the<br>message, mark<br>shallow"] --> E
    C -- no --> E["drop marks of<br>complete histories"] --> F["walk, with virtual<br>parents; copies<br>without the pack"]
```

- **Merges.** `gst.__merge_detached` merges with `git merge-tree --write-tree` the split of HEAD and the
  subtree commit, two histories with a real merge base (the last commit merged, or one pushed since).
  It puts the result into the prefix, and commits it with HEAD as its only parent. On conflicts it
  stages them with `update-index --index-info`, puts the message into `SQUASH_MSG`, and stops: a plain
  `git commit` then makes the detached commit. As the resolution isn't known yet, its pack relies only
  on the objects of the parent's subtree, and it has no `git-subtree-tree`; `git subtree seal` adds it.
- **The recorded tree.** `git-subtree-tree` has the hash of the subtree in the commit. When split
  processes a detached commit, `gst.__check_sealed_tree` compares it with the actual one, and stops if
  they differ: the split history would get an extra commit for the change, and the pack, which leaves
  out what the subtree has, may lack objects in other clones. Changes of the message pass; text added
  below the trailers doesn't hide them. Commits split already come from the cache, unchecked.
- **`git subtree seal`** writes a new pack and tree into the message of HEAD, and changes nothing else.
  It skips other commits, so that `git rebase --exec` can run it on all.
- **Adds** carry only `git-subtree-dir` and `git-subtree-parent`, no mainline trailer, which a rebase
  would make wrong.
- **Shallow marks** must stay while a ref reaches a split commit built on the marked commit: without
  them, `fsck` reports a broken link and `gc` aborts. Split adds them when it restores commits, and
  drops those whose history became complete, e.g. after `git fetch --unshallow <upstream>`. A plain
  fetch into a repository with marks doesn't deepen them.
- **Restoring** unpacks into a quarantine first and checks that the trees are whole, so a pack that
  lacks objects stops split without leaving the clone broken. Fetching the subtree commit helps then.
- **Copies** of detached commits leave out the pack and `git-subtree-tree`
  (`gst.__print_message_without_pack`), so they never reach the split history or upstream.
- **`git subtree unpack [-P <prefix>] [<commit>...]`** restores the subtree commits of the detached
  commits given, or of all in HEAD's history, as split does; with `--stdout` it prints the pack of
  one, for `git index-pack --stdin` or inspection.
- **Refused:** `--squash` and `split --rejoin` with detached subtrees.
- **Speed:** without detached commits, a split costs one `git log` more. A fresh clone with 100
  detached merges restores them once in its first split, about 3 s more; later splits are as fast as
  usual. Each 10 MB of packs in the history adds about 0.1 s per `git log --grep`, three per split.
- **git's own `git subtree`** doesn't know detached commits: on a fresh clone it can't split adds, and
  it leaves merged subtree commits out of the split history, so that a push fails as a non-fast-forward.

## Kept from the original

For identical behavior, these stay as the original has them: `read` without `-r` (a backslash in a
commit message escapes the next character), the word splitting of `-S<key>` and `--onto`, and the
errors of `gst.__find_latest_squash` in a rejoin, which stop only its subshell. The cache directory
of the original was one per run (`subtree-cache/<pid>`) and never removed; this one is reused, and
pruned.

# License

GPL-2.0, see [COPYING](COPYING).
