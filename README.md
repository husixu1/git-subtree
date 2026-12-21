# About

A *subtree* is a directory of a repository whose history can also live in a repository of its own.
`git subtree` moves history between the two: `add`, `merge` and `pull` bring another project's
history into the directory, and `split` and `push` turn the history of the directory back into
commits of that project. Unlike with submodules, the files are part of the main repository: every
clone has them, and only those who sync the subtree need to know about it.

Typical uses:

- **Publish a subdirectory of a private repository**, such as a library, documentation or examples
  that you develop with private code: `push` publishes the history of the directory alone.
- **Vendor another project and maintain it in place**: `add` it once, `pull` its updates, and `push`
  your changes back.
- **Extract a directory into a new repository**, with its history.

This is git's `git subtree` (`contrib/subtree` of git 2.54) rewritten in bash. Its commands,
options, messages and commits are those of the original, as git's own tests check, which `tests/`
holds as bash_unit tests. It adds:

- **An incremental split.** A cache makes each split process only the commits since the last one,
  with the result of a full split: about 0.2 s instead of 8 s on 400 commits. It survives rebases,
  and needs neither `--rejoin` nor extra commits in the main history: it automates what
  `--graft-parent`, a patch from a Stack Overflow answer of 2013, did by hand.
- **Detached subtrees** (`--detached`): `add`, `merge` and `pull` without merge commits, so the main
  history stays linear and free of the project's history, while `split` gives the same result on
  every clone.
- **Smaller things:** an editor for the commit messages of `add`, `merge` and `pull`; `split
  --branch --force` and `push … +<branch>` for rewritten histories; `drop-cache`, `unpack` and
  `seal`.

# Usage

Install `git-subtree.sh` as `git-subtree` in git's exec path (`git --exec-path`) to replace git's
version, or as `git-<name>` anywhere on your `PATH` to run it as `git <name>` beside git's. It needs
bash 5, git and GNU coreutils, on Linux; detached merges need git 2.38 or newer.

## Publish a subdirectory

```sh
git subtree split --prefix=docs --branch=docs-public   # the history of docs/ as a branch
git push public docs-public:main
git subtree push --prefix=docs public main             # or both in one step
```

Split commits are the same on every clone and every run, so the published history only grows. That
changes when you rewrite the main history, e.g. with `git reset` or a rebase: the split history then
changes too, `--branch` moves the branch back only with `--force`, and `push` needs a `+` before the
branch (`git subtree push --prefix=docs public +main`).

## Vendor a project

```sh
git subtree add  --prefix=vendor/lib https://example.com/lib.git v1.2    # once
git subtree pull --prefix=vendor/lib https://example.com/lib.git v1.3    # updates
git subtree push --prefix=vendor/lib https://example.com/lib.git my-fix  # your changes back
```

Commit to `vendor/lib` like to any other directory; `push` turns those commits into commits on top
of the project's history. With `--squash`, `add` and `pull` bring in one commit instead of the
project's history.

## Without merge commits

```sh
git subtree add  --detached --prefix=vendor/lib https://example.com/lib.git v1.2
git subtree pull --detached --prefix=vendor/lib https://example.com/lib.git v1.3
git config subtree.detached true      # the default for this repository; --no-detached overrides it
```

A detached add or merge is a commit with a single parent. Its message names the project's commit and
carries what a split needs of it, so `split` and `push` work on any clone, also a fresh one.

- **Conflicts:** `pull` stops like `git merge --squash`: resolve them, `git add`, and `git commit`.
- **Limits:** messages may carry up to 10 MiB of objects (`subtree.detachedPackLimit`). `--squash`
  and `split --rejoin` don't work with detached subtrees, and git's own `git subtree` doesn't
  understand them.
- **By hand:** `git subtree unpack [--prefix=<prefix>]` restores the project's commits that the
  messages carry, and `unpack --stdout <commit>` prints those of one commit as a pack.
- **Changing them:** keep changes of the subtree in commits of their own. Amending one into a
  detached commit stops the next split; replacing its message, e.g. with `git commit --amend -m`,
  cuts the link to the project without a warning. [Changing a detached
  commit](#changing-a-detached-commit) says what is safe, and what to do when split stops.

## Commit messages

In a terminal, `add`, `merge` and `pull` open your editor for the commit message, as `git merge`
does, unless `-m` gives one; `--edit` and `--no-edit` decide, and `GIT_MERGE_AUTOEDIT=no` turns it
off. Scripts without a terminal get no editor. The trailers are added after you save, and an empty
message aborts without changing anything. After a merge with conflicts, `git commit` opens the
editor instead.

## The cache

The cache lives in `subtree-cache/` of the git directory, shared by all worktrees. The reflog of a
ref per cache, `refs/subtree-cache/<name>`, keeps its split commits from git's gc for 30 days after
the last split; `git log --all` doesn't show them.

```sh
git config 'gc.refs/subtree-cache/*.reflogExpireUnreachable' never   # keep them for good
git subtree drop-cache [--prefix=<prefix>]                           # remove the caches
git subtree split --prefix=docs --no-cache                           # split everything again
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
| `--detached` | add, merge, pull | no merge commit (default: `subtree.detached`) |
| `-m`, `--message=<message>` | add, merge, pull | the commit message |
| `-e`, `--edit`, `--no-edit` | add, merge, pull | edit the commit message |
| `--stdout` | unpack | print the pack of a detached commit |

`split` and `push` also take the options of `add` and `merge` with `--rejoin`. Run the tests from
this directory with `tests/bash_unit tests/test-*.sh`; they need git, and gpg for the signing tests.

# How it works

`add`, `merge` and `pull` bring the project's history into the directory, the *prefix*; `split` and
`push` turn the history of the prefix back into commits of the project.

```mermaid
flowchart LR
    sub[(subtree repository)] -- "add / merge / pull<br>(merge -Xsubtree)" --> main[(main repository<br>prefix/)]
    main -- "split / push<br>(rewrite history)" --> sub
```

Later runs find where earlier ones left off by the trailers of the commits they made:

| Commit | Subject | Trailers |
|---|---|---|
| add | `Add 'dir/' from commit '<commit>'` | `git-subtree-dir`, `git-subtree-mainline` (HEAD before), `git-subtree-split` (the project's commit) |
| squash | `Squashed 'dir/' content from commit <commit>` | `git-subtree-dir`, `git-subtree-split` |
| rejoin | `Split 'dir/' into commit '<commit>'` | `git-subtree-dir`, `git-subtree-mainline` (the commit split), `git-subtree-split` (its split commit) |
| detached add or merge | `Add 'dir/' …`, `Merge 'dir/' …` | `git-subtree-dir`, `git-subtree-parent`, `git-subtree-tree`, after a pack ([Detached subtrees](#detached-subtrees)) |

## Code layout

| Section | Functions | Role |
|---|---|---|
| Log | `gst.inf`, `gst.wrn`, `gst.err`, `gst.crt`, `gst.dbg`, `gst.__progress` | output; `gst.crt` prints and exits 1, like `die` |
| Main | `gst.__normalize_args`, `gst.parse_args`, `gst.main` | read the options into a dict, check the prefix, run `gst.<command>` |
| Helpers | `gst.__cache_*`, `gst.__find_*`, `gst.__copy_*`, `gst.__process_split_commit`, ... | the cache, the trailers, the split commits |
| Detached | `gst.__write_pack_block`, `gst.__split_message`, `gst.__restore_virtual_parents`, `gst.__update_shallow`, `gst.__edit_message`, ... | packs in messages, virtual parents, shallow marks, the editor |
| Commands | `gst.add`, `gst.merge`, `gst.split`, `gst.pull`, `gst.push`, `gst.unpack`, `gst.seal`, `gst.drop_cache` | one per command |

The options live in one dict, `opts` of `gst.main`, which also holds `dir`, the prefix without `./`
and a trailing slash. Commands get its name as their first argument; helpers get the values they
need, or its name where they need several. The only global state is the log's: `log_quiet`,
`log_debug`, and `indent`, the depth of calls for `--debug`.

## Option parsing

`gst.__normalize_args` has `git rev-parse --parseopt` normalize the arguments against the spec in
`spec`, and `eval`s what it prints: `set -- <args>`, or the usage and an `exit`. `gst.parse_args`
then reads them twice: first only the command and `--rejoin`, which decide what options are allowed,
then all, into the dict. Every boolean starts as `true` or `false`; `subtree.detached` gives the
default of `--detached`. The dict's `count` tells how many arguments that took; the rest go to the
command.

```mermaid
flowchart LR
    A["args"] --> B["parseopt<br>eval set --"] --> C["pass 1:<br>command, --rejoin"] --> D["allowed:<br>split / addmerge"]
    D --> E["pass 2:<br>gst.__set_option"] --> F["check prefix"] --> G["gst.(command)"]
    E -- option of another command --> X[["die"]]
```

`gst.__set_option <commands> [<key> [<value>]]`, which exists only while parsing, checks that the
command takes the option, and sets it. `split` and `push` take the options of `add` and `merge` with
`--rejoin`, as they then add or merge.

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

The add commit has HEAD and the project's commit as parents:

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

With `--squash`, the second parent is a *squash* commit instead: the tree of the project's commit,
without its history, as `Squashed 'lib/' content from commit s2`. `gst.__new_squash_commit` makes
it. Each later squash has the previous one as its parent, so the squashes form a history of their
own.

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
which maps the root of the project's history to the prefix. With `--squash`, it merges a new squash
instead, made on top of the last one, which `gst.__find_latest_squash` finds.

```mermaid
flowchart LR
    A["commit"] --> B{"--squash?"}
    B -- no --> M["git merge -Xsubtree"]
    B -- yes --> C["find latest squash<br>old squash, old split"] --> D{"same commit?"}
    D -- yes --> Z[["done: already at it"]]
    D -- no --> E["new squash<br>parent: old squash"] --> M
```

A merge brings in the new commits of the project, `s3` here, with git's merge commit:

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

With `--squash`, the main history gets only a squash of `s2..s3`, on top of the last squash:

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
at the first commit with a split trailer. For a rejoin it takes the commit that the rejoin merged,
its second parent, as if it were a squash.

## split

`split` rewrites the history of the main repository into one of the prefix alone: each commit that
changes the prefix becomes a commit whose tree is that of the prefix, and each other commit maps to
the split commit of its parent. It first walks the history, splitting what no earlier split did:

```mermaid
flowchart LR
    A["commit<br>to split"] --> C["--onto: map its<br>commits to<br>themselves"]
    C --> D["find existing<br>splits"] --> B["load the cache,<br>exclude its tips"]
    B --> E["rev-list"] --> F["process<br>each commit"]
```

and then finishes with the split commit of the commit it split:

```mermaid
flowchart LR
    G["split commit;<br>save the cache"] --> H{"--rejoin?"}
    H -- yes --> I["add or merge<br>it back"] --> J
    H -- no --> J{"--branch?"}
    J -- yes --> K["update-ref,<br>fast-forward"] --> L["print it"]
    J -- no --> L
```

### The cache

A split commit depends only on its commit and the split commits of its parents. So once made, a
mapping from commits to split commits holds for every later split with the same options, and as it
is keyed by commit hashes, a rewritten history simply brings new keys. `split` keeps the mapping in
memory, `split_cache`, with `split_notree` for the commits without the prefix, and saves it in
`subtree-cache/<options>-<mappings>/` of the common git directory:

| File | Content |
|---|---|
| `map` | `<commit> <split commit>`, one per line |
| `notree` | the commits without the prefix |
| `tips` | the commits split so far that no other one contains, and that a branch or tag does |
| `prefix` | the prefix, for `drop-cache` |

The name holds two hashes of what changes the result: one of the prefix, `--annotate`, `-S`,
`--onto` and `--ignore-joins`, and one of the mappings that trailers in the history give (see
below). Other options, other subtrees and histories with another rejoin thus use other caches.

A split then lists only the commits since the tips of earlier splits, and takes the split commits of
their parents from the cache: the same commits that a full split makes. After a rebase, the
rewritten commits are new, so split processes them, and the old ones stay unused. A fresh clone has
no cache, so its first split is a full one; `--no-cache` removes the cache and splits everything
again.

```mermaid
gitGraph
    commit id: "c1"
    commit id: "c2" tag: "tip of split 1"
    commit id: "c3"
    commit id: "c4" tag: "split 2"
```

Here split 2 processes only `c3` and `c4`, and builds their split commits on the cached one of `c2`.

```mermaid
flowchart LR
    A["trailers,<br>options"] --> K["key"] --> L["load map,<br>notree, tips"]
    L --> V["drop entries<br>that git pruned"] --> R["rev-list rev<br>^tips ^boundaries"]
    R --> P["process only<br>new commits"] --> S["save map, notree,<br>tips + rev; ref"]
    S --> X["prune old<br>caches"]
```

The cache keeps its split commits, and only as long as git would keep them:

- **The ref.** The reflog of `refs/subtree-cache/<name>` keeps the last split commit from gc. The
  ref itself points to the empty tree, so `git log --all` doesn't show the split history, and `git
  push --mirror` publishes nothing but the ref. Each split adds two entries: to the split commit,
  and back to the empty tree.
- **Retention.** The entries expire as unreachable ones do, after `gc.reflogExpireUnreachable`, 30
  days by default from the last split; `gc.refs/subtree-cache/*.reflogExpireUnreachable` sets it for
  the cache alone. gc then prunes the split commits, and the cache makes them again.
- **Loading** drops, in one `git cat-file --batch-check`, the entries whose commit or split commit
  git pruned, such as those that a rebase replaced once their reflog expired.
- **Saving** keeps as tips only commits that no other tip contains (`git merge-base --independent`)
  and that a branch, tag or remote branch contains (`git for-each-ref --contains`).
- **Pruning** after each save removes caches with their refs: of the same options, all but the 3
  newest others, as each rejoin or squash merge starts a new cache; and every cache unused for 90
  days, also the `subtree-cache/<pid>` directories that the original script left.
- **Dropping:** `git reflog expire --expire-unreachable=now --all` and `git gc --prune=now` prune
  the split commits at once. `git subtree drop-cache [--prefix=<prefix>]` removes the caches of one
  subtree, or all of them, with their refs, so that gc prunes their split commits. With `--prefix`,
  it also removes the caches of older versions, which have no `prefix` file.

Before the walk, `gst.__find_existing_splits` fills the cache from the trailers of earlier runs:

```mermaid
flowchart LR
    A["git log --grep<br>git-subtree-dir"] --> B{"trailers"}
    B -- "split only (squash)" --> C["cache: squash → split"]
    B -- "mainline + split<br>(add, rejoin)" --> D["cache: mainline → split<br>split → split"]
    D --> E["exclude ^mainline^<br>and ^split^ from rev-list"]
```

With `--ignore-joins` only adds count, so the history after a rejoin is split again. Within a split,
`split_trees` keeps the trees of the split commits, so that git is asked only for those of others.

### Processing a commit

`gst.__process_split_commit` runs for each commit that rev-list gives, oldest first. It processes a
parent that rev-list gave later, or not at all, first, recursively (`gst.__check_parents`).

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

A copy keeps the author, committer, dates and message of the original, with the text of `--annotate`
before the message, so splitting the same history again gives the same commits:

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

Splitting `change lib 2` gives `s1, s2, change lib, change lib 2`: the add maps to the project's
commit that it added, `change main` to the split commit of its parent, and the others are copied.

### --onto

`--onto=<commit>` is for a subtree that came in without `add`, e.g. with `git merge -s subtree` or
`git read-tree --prefix`: its commits are in the history, but no trailer says so. `split` maps the
commits of `--onto` to themselves, so the merge reuses `s2`, which has the same tree, and the split
history continues the project's. Without it, `s1` and `s2` have no prefix and map to nothing, and
the split history starts over, with a copy of the merge as its root.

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

`--rejoin` merges the split history back into HEAD, with a message whose trailers let the next split
start from there: as an add the first time, when there is no squash yet, else as a merge.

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

`push <repository> [+][<commit>:]<branch>` splits the commit, HEAD by default, and runs `git push
<repository> <split commit>:refs/heads/<branch>`, forced with a `+`. Otherwise the remote branch
must be an ancestor of the split commit. With the cache, a push splits only the commits since the
last one.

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

With `--detached`, or `subtree.detached`, `add`, `merge` and `pull` make a commit with HEAD as its
only parent. The project's history stays out of the main history, which stays linear, also through
rebases, which drop merge commits; `split` gives the same split history as for merges, on every
clone.

```mermaid
gitGraph
    commit id: "m1"
    commit id: "Add 'lib/' (detached)" tag: "parent s2 + pack"
    commit id: "change lib"
    commit id: "Merge 'lib/' (detached)" tag: "parent s3 + pack"
```

A merge parent gives split two things, which a detached commit carries in its message instead:

- **The link.** The trailer `git-subtree-parent: <commit>` names the project's commit. Split reads
  these once (`gst.__find_virtual_parents`), and adds them to the parents that rev-list gives, as
  *virtual parents*, which map to themselves.
- **The objects** of that commit, which `commit-tree -p` and the tree comparison need. Its history
  isn't needed: the commit is marked shallow in `.git/shallow`, as in a `clone --depth`. The message
  carries the commit, and the objects of its tree that the subtree in the commit lacks: after an add
  only the commit, about 250 bytes, as its tree is the subtree; after a merge also the files where
  your changes won. `git pack-objects` packs them, and base64 puts them before the trailers:

```
Merge 'lib/' from commit '3f2a…'

-----BEGIN GIT SUBTREE PACK 284-----
UEFDSwAAAAIAAAABnQt4nJXLQQqDMBBA0X1OkX0pJJMxiVBKr5LMjChoIlHB4xfP0OX/8EA…
-----END GIT SUBTREE PACK-----

git-subtree-dir: lib
git-subtree-parent: 3f2a…
git-subtree-tree: 91bc…
```

The pack is not a trailer, as git parses trailers in time quadratic in their size: 13.8 s for 10 MB.
The BEGIN line has the length of the base64, so a script reads up to it and hands the rest to `head
-c`. Packs above `subtree.detachedPackLimit`, 10 MiB by default, stop the command with a hint to
merge without `--detached`, and above 1 MiB it warns; up to that size, everyday git commands stay
under a second.

```mermaid
flowchart LR
    A["split"] --> B["find virtual<br>parents"] --> C{"missing?"}
    C -- yes --> D["unpack from the<br>message, mark<br>shallow"] --> E
    C -- no --> E["drop marks of<br>complete histories"] --> F["walk, with virtual<br>parents; copies<br>without the pack"]
```

- **Merges.** `gst.__merge_detached` merges the split of HEAD with the project's commit, using `git
  merge-tree --write-tree`, so the merge base is a real one: the last commit merged, or one pushed
  since. It puts the result into the prefix and commits it with HEAD as the only parent. On
  conflicts it stages them with `update-index --index-info`, writes the message to `SQUASH_MSG`, and
  stops, so that a plain `git commit` makes the detached commit. As the resolution isn't known yet,
  that pack relies only on the objects of the parent's subtree, and has no `git-subtree-tree`, which
  `git subtree seal` adds.
- **Adds** carry no mainline trailer, as a rebase would make it wrong.
- **The recorded tree.** `git-subtree-tree` has the hash of the subtree in the commit. When split
  processes a detached commit, `gst.__check_sealed_tree` compares it with the actual one, and stops
  if they differ: the split would get an extra commit for the change, and in other clones the pack
  may lack objects. Changes of the message pass, and trailers below added text are still found.
  Commits that the cache knows aren't checked again.
- **Restoring** unpacks into a quarantine first, and checks that the trees are whole, so a pack that
  lacks objects stops split without breaking the clone; fetching the project's commit helps then.
- **Shallow marks** must stay while a ref reaches a split commit built on the marked commit: without
  them, `fsck` reports a broken link and `gc` aborts. Split adds them when it restores commits, and
  drops those whose history became whole, e.g. after `git fetch --unshallow <upstream>`; a plain
  fetch doesn't deepen them.
- **Copies** of detached commits leave out the pack and `git-subtree-tree`
  (`gst.__print_message_without_pack`), so neither reaches the split history or the project.
- **`seal`** writes a new pack and tree into the message of HEAD, and changes nothing else. It skips
  other commits, so that `git rebase --exec` can run it on all.
- **`unpack [--prefix=<prefix>] [<commit>...]`** restores the project's commits of the detached
  commits given, or of all in HEAD's history, as split does; `--stdout` prints the pack of one.
- **Speed:** without detached commits, a split costs one `git log` more. A fresh clone with 100
  detached merges restores them in its first split, about 3 s more; later splits are as fast as
  usual. Each 10 MB of packs in the history adds about 0.1 s for each of the three `git log --grep`
  of a split.
- **Git's own `git subtree`** doesn't know detached commits: on a fresh clone it can't split adds,
  and it leaves the merged commits out of the split history, so that a push fails as a
  non-fast-forward.

## Changing a detached commit

`split` reads the message of a detached commit, and expects its subtree to be what the project's
commit gave. So amend, reword and squash such commits with care, and keep changes of the subtree in
commits of their own:

| Change | Split after a detached add | Split after a detached merge |
|---|---|---|
| Files outside the subtree | the same | the same |
| Subject, body, author, text added below the trailers | the same | **new commits** from the merge on (1) |
| The subtree: an amend with files in it, or a fixup squashed into the commit | **stops**, names the commit | **stops**, names the commit |
| The pack, between `BEGIN` and `END GIT SUBTREE PACK` | the same here, **stops** in fresh clones (2) | the same here, **stops** in fresh clones (2) |
| `git-subtree-dir` or `git-subtree-parent`, or the whole message, as `git commit --amend -m` does | **link lost, without a warning** | **link lost, without a warning** |

1. Where the merge combined the project's changes with yours, its split commit is a copy, with the
   same message and author. That is fine before you push the split; after it, the next push is
   rejected.
2. Where the project's commit doesn't exist already. `split` says so, and changes nothing.

`push`, and `merge` and `pull` with `--detached`, split too, so they stop as well. To edit a
message, use `git commit --amend` without `-m`, and keep everything from the `BEGIN` line on.

### After an add

In these graphs, `project` is the project's history, whose `s2` you added to `main`, and `C` changes
the subtree. `split before` is what you pushed, and `split now` what the next split gives; `C
(split)` is the split commit of `C`, and `(new)` marks split commits not pushed yet.

**1. A commit of its own**, `fix`, only adds to the split, and pushes keep working:

```mermaid
gitGraph
    branch project
    checkout main
    commit id: "m1"
    checkout project
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    commit id: "fix"
    checkout project
    branch "split before"
    commit id: "C (split)" tag: "pushed"
    branch "split now"
    commit id: "fix (split)"
```

**2. `fix` amended into the add** stops the split. Accepted, with `seal` or `--allow-modified`, it
makes the add differ from `s2`, so the add gets a split commit too, and all split commits after it
are new: the split diverges from what you pushed, and the next push is rejected.

```mermaid
gitGraph
    branch project
    checkout main
    commit id: "m1"
    checkout project
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add + fix" tag: "detached: s2"
    commit id: "C"
    checkout project
    branch "split before"
    commit id: "C (split)" tag: "pushed"
    checkout project
    branch "split now"
    commit id: "Add + fix (new)"
    commit id: "C (new)"
```

**3. Lost trailers** leave the add without a link to `s2`. The split starts over with a root of its
own, and shares nothing with the project; nothing warns you until the next push is rejected.

```mermaid
gitGraph
    branch project
    checkout main
    branch "split now" order: 3
    checkout main
    commit id: "m1"
    checkout project
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "no trailers"
    commit id: "C"
    checkout project
    branch "split before" order: 2
    commit id: "C (split)" tag: "pushed"
    checkout "split now"
    commit id: "Add (new root)"
    commit id: "C (new)"
```

### After a merge

Here you merged `s3` of the project later, and committed `D` after that. The split history joins
both sides: its merge has your last split commit and `s3` as parents.

**1. A commit of its own**, `fix`, only adds to the split, as after an add:

```mermaid
gitGraph
    branch project
    checkout main
    commit id: "m1"
    checkout project
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    checkout project
    branch "split before"
    commit id: "C (split)"
    checkout project
    commit id: "s3"
    checkout main
    commit id: "Merge" tag: "detached: s3"
    commit id: "D"
    commit id: "fix"
    checkout "split before"
    merge project id: "Merge (split)"
    commit id: "D (split)" tag: "pushed"
    branch "split now"
    commit id: "fix (split)"
```

**2. `fix` amended into the merge** stops the split. Accepted, it leaves the split commits before
the merge as they are, but makes a new merge and new commits after it: the split diverges there, and
the next push is rejected. Changing only the subject or author of a merge that combined changes does
the same, without a stop.

```mermaid
gitGraph
    branch project
    checkout main
    commit id: "m1"
    checkout project
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    checkout project
    branch "split before"
    commit id: "C (split)"
    branch "split now"
    checkout project
    commit id: "s3"
    checkout main
    commit id: "Merge + fix" tag: "detached: s3"
    commit id: "D"
    checkout "split before"
    merge project id: "Merge (split)"
    commit id: "D (split)" tag: "pushed"
    checkout "split now"
    merge project id: "Merge + fix (new)"
    commit id: "D (new)"
```

**3. Lost trailers** leave the merge without a link to `s3`. The new split has the changes of `s3`,
but in an ordinary commit of yours, not a merge: the next push is rejected, and the next merge of
the project no longer knows that `s3` is in.

```mermaid
gitGraph
    branch project
    checkout main
    commit id: "m1"
    checkout project
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    checkout project
    branch "split before"
    commit id: "C (split)"
    branch "split now"
    checkout project
    commit id: "s3"
    checkout main
    commit id: "Merge" tag: "no trailers"
    commit id: "D"
    checkout "split before"
    merge project id: "Merge (split)"
    commit id: "D (split)" tag: "pushed"
    checkout "split now"
    commit id: "Merge (no merge)"
    commit id: "D (new)"
```

### If split stops

- **An accident:** move the change into a commit of its own. The split then only gains that commit.
- **Intended, or made by a rebase:** renew the commit. That writes the pack and the recorded tree
  again, and rewrites the commits after it:

  ```sh
  git subtree seal                                 # the last commit
  git rebase --exec 'git subtree seal' <commit>^   # all since <commit>
  ```

- **Published, so you can't rewrite it:** accept it as it is. A fresh clone may need the project's
  commits first, from `git fetch <repository> <ref>`:

  ```sh
  git subtree split --prefix=vendor/lib --allow-modified
  ```

A lost trailer `split` can't find by itself: get the old commit back from `git reflog`, or copy its
message from the `BEGIN` line on.

## Kept from the original

For identical results, these stay as the original has them: `read` without `-r`, so a backslash in a
commit message escapes the next character; the word splitting of `-S<key>` and `--onto`; and the
errors of `gst.__find_latest_squash` in a rejoin, which stop only its subshell. Two things differ on
purpose: the original made one cache directory per run, `subtree-cache/<pid>`, and never removed it,
where this one reuses and prunes them; and it took a `+` before the refspec of `push` but pushed
without force.

# License

GPL-2.0, see [COPYING](COPYING).
