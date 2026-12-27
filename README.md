# About

![](res/vibecoded.svg)

A *subtree* is a directory of your repository that is also a project of its own, with its own
repository. `git subtree` copies commits between the two:

- `add`, `merge` and `pull` bring commits of the project into the directory.
- `split` and `push` turn your commits to the directory into commits of the project.

The files are ordinary files of your repository, and everyone who clones it gets them. Only those
who sync with the project need this tool. That is the difference to submodules.

You can use it to:

- **Publish a directory of a private repository**, such as a library or its documentation.
- **Use another project and change it in place.** Pull its updates, and push your changes back.
- **Move a published library into another repository**, and keep publishing it from there.
- **Extract a directory into a new repository**, with its history.

This is a bash version of git's own `git subtree` (from git 2.54). It has the same commands, options
and results, and passes git's tests for it. It adds:

- **Fast splits.** `split` remembers its results, and only looks at new commits. On 400 commits,
  that takes 0.2 s instead of 8 s.
- **No merge commits, if you like.** With `--detached`, your history stays a straight line. `split`
  still gives the same result on every clone.
- **Exact copies.** With `seal`, `split` can reproduce any given commit, down to its hash.
- **Tags.** `push`, `pull` and the new command `fetch` bring over the tags of the project too.
- **Smaller things.** You can edit the messages of `add`, `merge` and `pull`. You can force `split
  --branch` and `push` after you rewrote your history.

# Usage

You need Linux, bash 5, git and GNU coreutils. Detached merges need git 2.38 or newer. Install the
script in one of two ways:

- To replace git's version, copy `git-subtree.sh` to `git-subtree` in the directory that `git
  --exec-path` prints.
- To keep git's version, put the script on your `PATH` as `git-<name>`, and run it as `git <name>`.

These words appear often below:

| Word | Meaning |
|---|---|
| project | the repository that the directory is shared with |
| prefix | the path of the directory in your repository, e.g. `vendor/lib` |
| split commit | the commit of the project that `split` makes from one of yours |
| trailer | a line like `Name: value` at the end of a commit message |

## Publish a directory

```sh
git subtree push --prefix=docs public main             # split docs/, and push the result

git subtree split --prefix=docs --branch=docs-public   # or in two steps
git push public docs-public:main
```

Every clone and every run gives the same split commits, so you can push again and again.

If you rewrite your history, e.g. with a rebase, the split commits change too. Then you must force
the update. Use `--force` with `split --branch`, or a `+` with `push`:

```sh
git subtree push --prefix=docs public +main
```

## Use another project

```sh
git subtree add  --prefix=vendor/lib https://example.com/lib.git v1.2    # once
git subtree pull --prefix=vendor/lib https://example.com/lib.git v1.3    # get updates
git subtree push --prefix=vendor/lib https://example.com/lib.git my-fix  # send your changes
```

In between, change `vendor/lib` and commit as usual.

`add` and `pull` bring the whole history of the project into yours. With `--squash`, they bring only
one commit.

## Avoid merge commits

Normally, `add` and `pull` make merge commits. With `--detached`, they make commits with one parent:

```sh
git subtree add  --detached --prefix=vendor/lib https://example.com/lib.git v1.2
git subtree pull --detached --prefix=vendor/lib https://example.com/lib.git v1.3
git config subtree.detached true      # make it the default; --no-detached turns it off once
```

We call these *detached commits*. The history of the project stays out of yours. The commit message
holds what `split` and `push` need instead, so they also work in a fresh clone.

Good to know:

- **Conflicts:** `pull` stops. Resolve them, then run `git add` and `git commit`.
- **Don't change files of the subtree in a detached commit**, e.g. with `git commit --amend`. Make a
  new commit instead. Otherwise the next `split` stops.
- **Don't replace the whole message**, e.g. with `git commit --amend -m`. Edit it in the editor, and
  keep everything from the `BEGIN` line on. [Changing a detached
  commit](#changing-a-detached-commit) has the details.
- **Limits:** `--squash` and `split --rejoin` don't work with detached commits. Git's own `git
  subtree` doesn't understand them.
- **Size:** a message can carry up to 10 MiB of data. `subtree.detachedPackLimit` changes that.

## Move a published library into another repository

You have a published library, `lib`. From now on, you want to develop it in the directory `lib/` of
another repository, `proj`. But the library should stay available as before: `git subtree push` must
continue its history, with the same commit hashes.

### Without the old history

If `proj` doesn't need the old history of `lib`, run one command in `proj`:

```sh
git subtree add --detached --prefix=lib https://example.com/lib.git main
```

`split` then gives the old commits of `lib`, followed by your new ones.

### With the old history

You need [git filter-repo](https://github.com/newren/git-filter-repo) for this. Make `proj` from a
clone of `lib`, and move the files to `lib/` in all commits. If you have a `proj` already, see
[below](#into-an-existing-repository) for the first two commands.

```sh
git clone --single-branch --no-tags https://example.com/lib.git proj
cd proj
git filter-repo --force --refs HEAD --path-rename :lib/
```

`--refs HEAD` limits this to the current branch. Without it, `filter-repo` rewrites all branches and
tags. It also writes a list to `.git/filter-repo/commit-map`. Each line has the hash of a commit of
`lib`, and the hash of the new commit made from it. The commands below read this list.

If you split `proj` now, you may not get the same commits back. `split` skips commits that change
nothing, such as an empty first commit, and some merges. It also can't restore signatures. One
such commit changes the hashes of all commits after it.

So use `seal` to tell `split` which commit of `lib` each commit must become.

Now seal all commits, in one of two ways. Use the first one, unless `lib` has merges that had
conflicts.

**With `git rebase`.** It makes all commits again, one by one, and runs a small script after each.
The script looks up the commit of `lib` in the list, and runs `seal`:

```sh
cat >.git/seal.sh <<'EOF'
# rebase writes its finished steps to "done". The last pick or merge made HEAD.
while read -r command first second rest; do
    case $command in
    p*) new=$first ;;  # pick <commit>
    m*) new=$second ;; # merge -C <commit>
    esac
done <.git/rebase-merge/done
line=$(grep " $new\$" .git/filter-repo/commit-map)
git subtree seal --prefix=lib "${line% *}"
EOF
git rebase --root --rebase-merges -x 'sh .git/seal.sh'
```

Rebase also repeats the merges. If a merge had conflicts, it stops there. It also stops if `seal`
finds that a merge has other files than the original. Then run `git rebase --abort`, and use the
second way.

**With `git replace`.** This works for every history, as it repeats no merges:

```sh
# Seal each commit of the branch
git rev-list HEAD | grep -Ff - .git/filter-repo/commit-map | while read -r old new; do
    git checkout -q "$new" &&
        git subtree seal -q --prefix=lib "$old" &&
        git replace "$new" HEAD || break
done
git checkout main

# Write the history again, with the sealed commits in place of the others
git filter-repo --force --refs HEAD --preserve-commit-hashes --replace-refs delete-no-add
```

`seal` can't change a commit, only make a new one. But the next commit still has the old one as its
parent. `git replace <old> <new>` tells git: "whenever you read `<old>`, use `<new>`". This is only
a note in your clone. The last command writes the history again without needing the note.

Check the result. Both commands must print the same hash:

```sh
git subtree split --prefix=lib
git ls-remote https://example.com/lib.git main
```

From now on, work in `proj` as usual, and publish the library from it:

```sh
git subtree push --prefix=lib https://example.com/lib.git main
```

#### Good to know

- **Sealing takes time**, about 3 minutes for 1000 commits.
- **You can seal fewer commits**, see [below](#seal-only-some-commits).
- **`origin` is still `lib`** in the new clone. Change it to the address of `proj` before you push:
  `git remote set-url origin <url>`.
- **You can still change authors, dates and messages** later. The split stays the same, as long as
  you keep the messages from the `BEGIN` line on, and the files in `lib/`. Use `--rebase-merges`
  when you rebase, as the split needs the merges. Git stops again at merges that had conflicts.
  Resolve them to the same files as before.

### Into an existing repository

If you have a `proj` already, get `lib` as a new branch, instead of the clone. Commit your changes
first, as `filter-repo` resets the files:

```sh
git fetch --no-tags https://example.com/lib.git main:lib-moved
git checkout lib-moved
```

Then go on with `git filter-repo` as above, and seal the commits. Use `lib-moved` for `main` in the
commands, except in `git ls-remote`. At the end, merge the branch:

```sh
git checkout main
git merge --allow-unrelated-histories lib-moved
```

Your other branches stay as they are.

### Seal only some commits

Most commits split into the original ones without a seal. If you seal only the others, it takes
less time, and most messages stay as they were. But then you can't rebase the moved commits later,
or change their authors, dates or messages: a commit without a seal would get another hash.

These commits need a seal:

- **Empty commits and some merges.** `split` skips commits that change nothing.
- **Signed commits**, and those with an old text encoding. `filter-repo` removes both.

This works only with `git replace`. A rebase makes you the committer of all commits after the first
sealed one, with the current date, so they all need a seal.

```sh
git clone --single-branch --no-tags https://example.com/lib.git proj
cd proj
git filter-repo --force --refs HEAD --preserve-commit-hashes --path-rename :lib/

git rev-list HEAD | grep -Ff - .git/filter-repo/commit-map | while read -r old new; do
    # diff-tree prints the changed files, but nothing for merges
    if [ -z "$(git diff-tree --root --no-commit-id --name-only "$old")" ] ||
        git cat-file commit "$old" | grep -qE '^(gpgsig|encoding)'; then
        git checkout -q "$new" &&
            git subtree seal -q --prefix=lib "$old" &&
            git replace "$new" HEAD || break
    fi
done
git checkout main
git filter-repo --force --refs HEAD --preserve-commit-hashes --replace-refs delete-no-add
```

Unlike above, the first `filter-repo` also has `--preserve-commit-hashes` here. Without it, it
updates hashes that messages mention, which would change the commits without a seal. Check the
result as above.

## Choose the split commit yourself

You can use `seal` for a single commit too:

```sh
git subtree seal --prefix=lib <commit>
```

This makes HEAD a detached commit that says: "split me into `<commit>`". `split` then uses exactly
`<commit>`, with its author, dates, message and signature. It does so even if HEAD changes nothing.

Two things must fit:

- `<commit>` has the same files as `lib/` in HEAD. Otherwise `seal` refuses it.
- The parents of `<commit>` are what the parents of HEAD split into. Otherwise `split` warns you,
  and makes a copy: with the same author, dates and message, but another hash and no signature.

## Tags

Your repository and the project can both have a tag `v1`. So the tags of the project get the prefix
in your repository: `lib/v1` there is `v1` in the project. Make them with `git tag`, on your own
commits. `lib/v1` means "`lib/`, as it is in this commit":

```sh
git tag -a lib/v1                                                          # on HEAD
git subtree push  --tags --prefix=lib https://example.com/lib.git main     # push it as v1
git subtree fetch --tags --prefix=lib https://example.com/lib.git          # get new tags
git subtree pull  --tags --prefix=lib https://example.com/lib.git main     # merge, and get tags
```

They are normal tags on your own commits. So `git push --tags` sends them to your repository's
remote, without the history of the project, and every clone has them.

Without `--tags`, no tags are pushed or made. `fetch` works like `git fetch`, and merges nothing.

Good to know:

- **`push --tags` pushes all tags in the history of the commit.** It skips those that the project
  has on the same commit. If the project has one on another commit, nothing is pushed, not even the
  branch. A `+` forces only the branch.
- **After a rebase, move your tags.** They still point to the old commits. `push` leaves them out,
  and names them.
- **`fetch` needs a commit of yours for each tag.** It takes the oldest one with the same split
  commit. There may be none: you haven't merged that commit yet, or a detached or squashed `pull`
  skipped it. Then `fetch` only lists the tag.
- **`fetch` doesn't move your tags**, except with `--force`.
- **Signatures don't fit the other commit.** `push` refuses signed tags, unless you add
  `--sign-tags`. It signs them again, with your key. `fetch` drops the signature, and says so.
- **Use `git subtree fetch` rather than `git fetch` for a remote of the project.** `git fetch` makes
  the tag `v1` in your repository, without the prefix. This turns it off: `git config
  remote.<name>.tagOpt --no-tags`.
- **`git describe` can find these tags too.** Add `--exclude 'lib/*'` if you don't want that.
- **Other names:** `git config subtree.tagPrefix st/` gives `st/lib/v1`. Characters that a tag can't
  have are encoded: the tags of `my lib/` start with `my%20lib/`.

## Edit messages

In a terminal, `add`, `merge` and `pull` open your editor for the message, like `git merge`. They
don't if you use `-m` or `--no-edit`, or set `GIT_MERGE_AUTOEDIT=no`. `--edit` always opens it.

An empty message cancels the command, and nothing changes. The trailers are added after you save.
After conflicts, `git commit` opens the editor instead.

## The cache

`split` keeps its results in `subtree-cache/` in the git directory. All worktrees share it. Old
results go away by themselves, 30 days after the last split. If you want to control it:

```sh
git subtree split --prefix=docs --no-cache       # split everything again
git subtree drop-cache [--prefix=<prefix>]       # remove the cache of one subtree, or of all
git config 'gc.refs/subtree-cache/*.reflogExpireUnreachable' never   # keep the results forever
```

## Options

| Option | Commands | Effect |
|---|---|---|
| `-P`, `--prefix=<prefix>` | all | the directory of the subtree |
| `-q`, `--quiet`, `-d`, `--debug` | all | less or more output |
| `-S[<key-id>]`, `--gpg-sign[=<key-id>]` | all | sign the new commits |
| `-b`, `--branch=<branch>` | split | create or update a branch with the result |
| `-f`, `--force` | split, fetch | update `--branch` even if that drops commits from it; move tags |
| `--onto=<commit>` | split | continue a history that came in without `add` |
| `--annotate=<text>` | split | put text before the messages of split commits |
| `--rejoin` | split | merge the result back into your history |
| `--ignore-joins` | split | ignore earlier `--rejoin` merges |
| `--no-cache` | split | split everything again |
| `--allow-modified` | split | accept detached commits whose subtree was changed |
| `--squash` | add, merge, pull | bring one commit instead of the history |
| `--detached` | add, merge, pull | make no merge commit |
| `-m`, `--message=<message>` | add, merge, pull | the commit message |
| `-e`, `--edit`, `--no-edit` | add, merge, pull | edit the message, or don't |
| `--tags` | push, pull, fetch | bring over the tags too |
| `--sign-tags` | push | sign the signed tags again |
| `<commit>` | seal | the commit that HEAD should split into |
| `--stdout` | unpack | print the pack of a detached commit |

`push` takes the options of `split`. With `--rejoin`, both also take those of `add` and `merge`.

To run the tests: `tests/bash_unit tests/test-*.sh`. They need git, and gpg for the signing tests.

# How it works

Read on if you want to change the script, or to know why it does what it does.

```mermaid
flowchart LR
    sub[(subtree repository)] -- "add / merge / pull<br>(merge -Xsubtree)" --> main[(main repository<br>prefix/)]
    main -- "split / push<br>(rewrite history)" --> sub
```

Commits made by `git subtree` have trailers. Later runs read them to find out what was done before:

| Commit | Subject | Trailers |
|---|---|---|
| add | `Add 'dir/' from commit '<commit>'` | `git-subtree-dir`; `git-subtree-mainline`: HEAD before; `git-subtree-split`: the project's commit |
| squash | `Squashed 'dir/' content from commit <commit>` | `git-subtree-dir`, `git-subtree-split` |
| rejoin | `Split 'dir/' into commit '<commit>'` | `git-subtree-dir`; `git-subtree-mainline`: the commit that was split; `git-subtree-split`: its split commit |
| detached | any | `git-subtree-dir`, `git-subtree-parent`, `git-subtree-commit`, `git-subtree-tree` ([Detached commits](#detached-commits)) |

## Code layout

| Section | Functions | Role |
|---|---|---|
| Log | `gst.inf`, `gst.wrn`, `gst.err`, `gst.crt`, `gst.dbg`, `gst.__progress` | output; `gst.crt` also exits with 1 |
| Main | `gst.__normalize_args`, `gst.parse_args`, `gst.main` | read the options, check the prefix, run `gst.<command>` |
| Helpers | `gst.__cache_*`, `gst.__find_*`, `gst.__copy_*`, `gst.__process_split_commit`, ... | the cache, the trailers, the split commits |
| Detached | `gst.__write_pack_block`, `gst.__split_message`, `gst.__restore_virtual_parents`, `gst.__copy_recorded`, `gst.__update_shallow`, `gst.__edit_message`, ... | the packs in messages, and the editor |
| Tags | `gst.__map_history`, `gst.__find_tags_to_push`, `gst.__fetch_tags`, `gst.__sign_tag`, ... | translate tags between the two repositories |
| Commands | `gst.add`, `gst.merge`, `gst.split`, `gst.fetch`, `gst.pull`, `gst.push`, `gst.unpack`, `gst.seal`, `gst.drop_cache` | one per command |

All options are in one dict, `opts` in `gst.main`. It also holds `dir`, the prefix without `./` and
without a slash at the end. Commands get the name of the dict as first argument. Helpers get single
values, or the name if they need many. Only the log uses global variables: `log_quiet`, `log_debug`
and `indent`.

## Option parsing

```mermaid
flowchart LR
    A["args"] --> B["parseopt<br>eval set --"] --> C["pass 1:<br>command, --rejoin"] --> D["allowed:<br>split / addmerge"]
    D --> E["pass 2:<br>gst.__set_option"] --> F["check prefix"] --> G["gst.(command)"]
    E -- option of another command --> X[["die"]]
```

1. `gst.__normalize_args` lets `git rev-parse --parseopt` check the arguments. Git prints them in a
   standard form, as a `set --` command, which the script runs with `eval`.
2. `gst.parse_args` looks for the command and `--rejoin`. They decide which options are allowed.
3. It reads all options into the dict. `gst.__set_option` stops at options of another command.

Booleans are always `true` or `false`, never empty. `count` is the number of arguments read. The
rest goes to the command.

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

The new commit has two parents: HEAD, and the commit of the project.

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

With `--squash`, the second parent is a *squash* commit. It has the files of the project's commit,
but not its history. Later squashes build on earlier ones, so they form a small history of their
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

`pull` fetches, and then merges. `merge` runs `git merge --no-ff -Xsubtree=<prefix>`. This option
tells git that the files of the project belong into the prefix.

```mermaid
flowchart LR
    A["commit"] --> B{"--squash?"}
    B -- no --> M["git merge -Xsubtree"]
    B -- yes --> C["find latest squash<br>old squash, old split"] --> D{"same commit?"}
    D -- yes --> Z[["done: already at it"]]
    D -- no --> E["new squash<br>parent: old squash"] --> M
```

Without `--squash`, the merge brings in the new commits of the project, here `s3`:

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

With `--squash`, it brings in one commit with the changes from `s2` to `s3`:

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

For this, `gst.__find_latest_squash` looks for the last squash in the history of HEAD. If it finds a
rejoin first, it uses the commit that the rejoin merged.

## split

`split` goes through your history, from old to new. A commit that changes the prefix gets a split
commit, which holds only the files of the prefix. Any other commit counts as the split commit of its
parent.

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

Here the result is `s1, s2, change lib, change lib 2`. The add gives `s2`, the commit that it added.
`change main` doesn't touch `lib/`, so it is left out.

First, `split` collects what it knows already, and goes through the rest:

```mermaid
flowchart LR
    A["commit<br>to split"] --> C["--onto: map its<br>commits to<br>themselves"]
    C --> D["find existing<br>splits"] --> B["load the cache,<br>exclude its tips"]
    B --> E["rev-list"] --> F["process<br>each commit"]
```

Then it saves the result, and prints it:

```mermaid
flowchart LR
    G["split commit;<br>save the cache"] --> H{"--rejoin?"}
    H -- yes --> I["add or merge<br>it back"] --> J
    H -- no --> J{"--branch?"}
    J -- yes --> K["update-ref,<br>fast-forward"] --> L["print it"]
    J -- no --> L
```

### One commit

`gst.__process_split_commit` handles one commit. If a parent has no result yet, it handles that
first.

```mermaid
flowchart LR
    A["commit"] --> B{"cached?"}
    B -- yes --> Z[["skip"]]
    B -- no --> C["process uncached<br>parents first"] --> D["split commits<br>of the parents"]
    D --> E{"prefix in the<br>commit?"}
    E -- yes --> G["copy or skip"] --> H["cache it<br>latest_old, latest_new"]
    E -- no --> F{"split parents?"}
    F -- none --> N["notree:<br>no result"]
    F -- "of the subtree's<br>own history" --> M["notree;<br>map to itself"]
    F -- "of your history" --> T["take an<br>empty prefix"] --> G
```

A commit without the prefix can be one of three things:

- **It is older than the subtree**, or on a branch that started before it. Then no parent has a
  split commit, and it gets none.
- **It belongs to the history of the subtree itself**, which has its files at the root. An add or a
  merge brings such commits in. They are their own split commits.
- **The prefix was deleted, or had no files yet.** Then the commit counts as one with an empty
  prefix. So the split shows the deletion too.

`gst.__copy_or_skip` decides whether the commit needs a split commit of its own:

```mermaid
flowchart LR
    A["tree of the prefix,<br>split parents"] --> B{"a parent with<br>the same tree?"}
    B -- no --> C["copy: commit-tree<br>with author, date,<br>message of the commit"]
    B -- yes --> D{"another parent with<br>commits it lacks, or<br>two unrelated ones?"}
    D -- yes --> C
    D -- no --> E["reuse that parent"]
```

A split commit keeps the author, dates and message of yours. `--annotate` puts text before the
message. The same input always gives the same hash.

### Earlier results in the history

`gst.__find_existing_splits` reads the trailers of earlier adds, squashes and rejoins. They tell
which split commits belong to which commits, so `split` doesn't need to look at anything older:

```mermaid
flowchart LR
    A["git log --grep<br>git-subtree-dir"] --> B{"trailers"}
    B -- "split only (squash)" --> C["cache: squash → split"]
    B -- "mainline + split<br>(add, rejoin)" --> D["cache: mainline → split<br>split → split"]
    D --> E["exclude ^mainline^<br>and ^split^ from rev-list"]
```

The mainline commit of an add has no prefix yet. It isn't mapped, but noted in `notree`. Otherwise a
branch that started there would seem to delete the prefix.

With `--ignore-joins`, only adds count.

### The cache

A split commit depends on two things only: your commit, and the split commits of its parents. So a
result stays valid forever, and can be used again. If you rewrite commits, they get new hashes, and
`split` handles them as new ones.

```mermaid
gitGraph
    commit id: "c1"
    commit id: "c2" tag: "tip of split 1"
    commit id: "c3"
    commit id: "c4" tag: "split 2"
```

Here the second split handles only `c3` and `c4`. The result is the same as that of a full split.

```mermaid
flowchart LR
    A["trailers,<br>options"] --> K["key"] --> L["load map,<br>notree, tips"]
    L --> V["drop entries<br>that git pruned"] --> R["rev-list rev<br>^tips ^boundaries"]
    R --> P["process only<br>new commits"] --> S["save map, notree,<br>tips + rev; ref"]
    S --> X["prune old<br>caches"]
```

Each cache is a directory `subtree-cache/<options>-<mappings>/`. `<options>` is a hash of the
options that change the result: the prefix, `--annotate`, `-S`, `--onto` and `--ignore-joins`.
`<mappings>` is a hash of what the trailers in the history say. The files are:

| File | Content |
|---|---|
| `map` | `<commit> <split commit>`, one pair per line |
| `notree` | commits without the prefix |
| `tips` | the last commits that were split; everything before them is done |
| `prefix` | the prefix, for `drop-cache` |

How long results are kept:

- **Protection from git.** `git gc` deletes commits that nothing points to. So each cache has a ref,
  `refs/subtree-cache/<name>`, whose reflog lists the split commits. The ref itself points to an
  empty tree, so `git log --all` doesn't show them.
- **Expiry.** The entries of the reflog expire after `gc.reflogExpireUnreachable`, 30 days by
  default. Then `git gc` deletes the split commits, and the next split makes them again.
- **Cleaning.** `split` ignores entries whose commits are gone. In `tips`, it keeps only commits
  that are still on a branch or tag, and that no other tip contains.
- **Old caches.** Of caches with the same options, the one in use and the 3 newest others stay.
  Caches that weren't used for 90 days are removed, also those left by git's own script.
- **At once.** Run `git subtree drop-cache`, then `git gc --prune=now`. To keep the cache files, run
  `git reflog expire --expire-unreachable=now --all` instead of `drop-cache`. `drop-cache --prefix`
  also removes caches of older versions, which don't say what their prefix is.

### --onto

Use `--onto=<commit>` if the project came in without `add`, e.g. with `git merge -s subtree` or `git
read-tree --prefix`. Then no trailer says which commits belong to the project. `--onto` does: that
commit and all before it are taken as they are.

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

Without `--onto`, `split` would start a new history, with a copy of the merge as its first commit.

### --rejoin

`--rejoin` merges the result back into your history. The trailers of that merge tell the next split
where to start. With the cache, you rarely need this. The first time, it works like an add; later,
like a merge.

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

`push <repository> [+][<commit>:]<branch>` splits `<commit>`, or HEAD, and pushes the result to
`<branch>`. The result must contain the remote branch, unless you force the push with `+`.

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

## Tags of subtrees

A tag of the subtree points to a commit of your history here, and to the split commit of that in the
other repository:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    commit id: "add lib" tag: "lib/v1"
    commit id: "change main"
    commit id: "change lib" tag: "lib/v2"
    checkout subtree
    commit id: "s1" tag: "v1"
    commit id: "change lib (split)" tag: "v2"
```

If `lib/v1` pointed to `s1` here too, `git push --tags` would send the whole history of the subtree
to your remote.

`gst.__map_history` finds the split commits. It runs `split`, and reads the map of its cache.
`split` leaves out what is older than a rejoin, so it runs again for the newest commit without a
result, until all have one.

```mermaid
flowchart LR
    A["tags lib/* in<br>the history"] --> B["split commit<br>of each"] --> C{"tag in the<br>project?"}
    C -- "same commit" --> D[["skip"]]
    C -- "other commit" --> E[["stop"]]
    C -- no --> F["translate it"] --> G["push --atomic,<br>with the branch"]
```

- **A tag without a message** is only a name. It is pushed as `<split commit>:refs/tags/v1`.
- **An annotated tag** is an object that holds its commit and its name. So it is written again with
  the split commit and `v1`. Tagger, date and message stay. The same input gives the same hash, so a
  tag keeps its hash on the way to your repository and back.
- **A signed tag** needs `git tag -s`, which only signs while it makes a tag of that name. Your
  repository may have a `v1` already. So this runs in an empty repository in the temporary
  directory, which uses the objects and the signing settings of yours.

`gst.__fetch_tags` goes the other way. It looks up the commits of your history by their split
commits, and leaves out those that split into themselves, as they are from the history of the
subtree.

`lib/sub/v1` can be the tag `sub/v1` of `lib/`, or `v1` of `lib/sub/`. If the history has trailers
for a subtree `lib/sub`, `push` takes it for the second.

## Detached commits

```mermaid
gitGraph
    commit id: "m1"
    commit id: "Add 'lib/' (detached)" tag: "parent s2 + pack"
    commit id: "change lib"
    commit id: "Merge 'lib/' (detached)" tag: "parent s3 + pack"
```

A merge commit gives `split` two things: a link to the project's commit, and that commit itself. A
detached commit has both in its message:

```
Merge 'lib/' from commit '3f2a…'

-----BEGIN GIT SUBTREE PACK 284-----
UEFDSwAAAAIAAAABnQt4nJXLQQqDMBBA0X1OkX0pJJMxiVBKr5LMjChoIlHB4xfP0OX/8EA…
-----END GIT SUBTREE PACK-----

git-subtree-dir: lib
git-subtree-parent: 3f2a…
git-subtree-commit: c07d…
git-subtree-tree: 91bc…
```

| Part | Meaning |
|---|---|
| pack | the commits named below, and those of their files that your commit doesn't have |
| `git-subtree-dir` | the prefix |
| `git-subtree-parent` | the project's commit that was added or merged; `split` uses it as a parent |
| `git-subtree-commit` | the commit that this one splits into |
| `git-subtree-tree` | a hash of the subtree's files, to notice later changes |

### What split does with them

```mermaid
flowchart LR
    A["split"] --> B["find virtual<br>parents"] --> C{"missing?"}
    C -- yes --> D["unpack from the<br>message, mark<br>shallow"] --> E
    C -- no --> E["drop marks of<br>complete histories"] --> F["walk, with virtual<br>parents; copies<br>without the pack"]
```

1. **Find.** It finds the detached commits, and reads the commits in `git-subtree-parent`. These are
   *virtual parents*: `split` treats them as parents, but git doesn't know of them.
2. **Restore.** If such a commit is missing, `split` takes it from the pack. It unpacks into a
   temporary directory first, and checks the result. So a damaged pack can't harm your repository.
3. **Mark.** The history of that commit is missing, and isn't needed. `split` lists the commit in
   `.git/shallow`, as `git clone --depth` does. Otherwise `git fsck` and `git gc` would fail. Once
   the history is there, e.g. after `git fetch --unshallow <project>`, `split` removes the entry. A
   plain fetch doesn't get the history.
4. **Check.** It compares the files with `git-subtree-tree`, and stops if they differ. It doesn't
   check commits in the cache again.
5. **Copy.** If there is a `git-subtree-commit`, `split` uses that commit. If its files or parents
   don't fit anymore, `split` makes a copy without the signature, and warns once if the parents
   changed. `--annotate` always makes a copy.

The pack, `git-subtree-commit` and `git-subtree-tree` never get into split commits.

### What the commands write

- **`add`** only needs `git-subtree-parent`, as it splits into that very commit. The pack takes
  about 250 bytes.
- **`merge` and `pull`** split HEAD, merge the result with the project's commit (`git merge-tree`),
  and put the files into the prefix. If both sides had changes, they also write
  `git-subtree-commit`. So the split stays the same if you change your message or author later.
- **After conflicts**, the result isn't known yet. So they leave out `git-subtree-commit` and
  `git-subtree-tree`, and prepare the message for your `git commit`. You can add both afterwards:

  ```sh
  git subtree seal --prefix=lib "$(git subtree split --prefix=lib)"
  ```

- **`seal`** updates the message of HEAD after a change of the subtree. If there is a
  `git-subtree-commit`, it is replaced by a copy with the new files, without the signature. If HEAD
  isn't detached, `seal` does nothing, so you can use it in `git rebase --exec`. `seal <commit>`
  sets `git-subtree-commit`.
- **`unpack [--prefix=<prefix>] [<commit>...]`** gets the project's commits out of the messages. You
  rarely need it, as `split` does the same. `unpack --stdout <commit>` prints the pack.

### Details

- **The pack isn't a trailer**, because git is slow with long trailers: 13.8 s for 10 MB. The number
  in the `BEGIN` line is the length of the text, so that a script can read it in one go.
- **Size.** Above 1 MiB there is a warning, above `subtree.detachedPackLimit` (10 MiB) an error. Up
  to there, the usual git commands stay below a second.
- **Speed.** The first split in a fresh clone with 100 detached merges takes about 3 s more. Later
  splits are as fast as usual. Every 10 MB of packs add about 0.1 s to each of the four searches
  through the history.
- **`unpack` leaves out the commit in `git-subtree-commit`**, as its parents may not exist yet.
  `split` stores it when they do.
- **Squashed detached commits** count as one: the last pack and the last trailers are used.
- **Git's own `git subtree`** can't split detached adds in a fresh clone. It treats detached merges
  as ordinary commits, so pushing its result is rejected.

## Changing a detached commit

Commits can change later, e.g. by `git commit --amend` or a rebase. What happens to the split
depends on what you change:

| Change | Detached add | Detached merge |
|---|---|---|
| Files outside the subtree | no effect | no effect |
| Subject, text, author, date | no effect | no effect; after conflicts: **new split commits** (1) |
| Files of the subtree | **split stops** | **split stops** |
| The pack | no effect here, **split stops** in fresh clones (2) | the same |
| `git-subtree-commit` removed | no effect | the split gets the current message and author |
| `git-subtree-dir` or `git-subtree-parent` removed, or the whole message replaced | **link lost, no warning** | **link lost, no warning** |

1. A merge with conflicts has no `git-subtree-commit`, unless you added it. New split commits are
   fine if you haven't pushed the old ones. If you have, the next push is rejected.
2. Unless the clone has the project's commit from elsewhere.

`push`, `merge --detached` and `pull --detached` also split, so they stop in the same cases.

The graphs below show the important cases. `project` is the history of the project. `split before`
is what you pushed already, and `split now` is what the next split gives. `(new)` marks split
commits that aren't pushed yet.

### After an add

You added `s2`, and then changed the subtree in `C`.

**1. You make a new commit `fix`.** This is the right way. The split grows by one commit:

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

**2. You amend the add with `fix`.** The split stops. You can accept the change with `seal` or
`--allow-modified`. But then the add no longer equals `s2`, so it gets a split commit of its own.
All later split commits are new, and the next push is rejected:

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

**3. You remove the trailers.** The link to `s2` is gone. The split starts a new history, which
shares nothing with the project. You only notice when the next push is rejected:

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

You merged `s3` later, and then committed `D`. The split now has a merge too: of your last split
commit and `s3`.

**1. You make a new commit `fix`.** Again, the split grows by one commit:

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

**2. You amend the merge with `fix`.** The split stops. If you accept the change, the split commits
before the merge stay the same. The merge and all later ones are new, and the next push is rejected:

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

The same happens if you change the message or author of a merge with conflicts. But then the split
doesn't stop first.

**3. You remove the trailers.** The link to `s3` is gone. The split has the changes of `s3`, but in
an ordinary commit instead of a merge. The next push is rejected. The next merge doesn't know that
`s3` is already there:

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

- **You changed the subtree by accident:** move the change into a new commit.
- **You meant it, or a rebase did it:** run `seal`. This changes the commit and all after it:

  ```sh
  git subtree seal                                 # for the last commit
  git rebase --exec 'git subtree seal' <commit>^   # for <commit> and all after it
  ```

- **You can't change the commit anymore**, because it is published: accept it as it is. In a fresh
  clone, you may need to get the project's commits first, with `git fetch <repository> <ref>`.

  ```sh
  git subtree split --prefix=vendor/lib --allow-modified
  ```

If you lost the trailers, `split` can't help. Find the old commit with `git reflog`, or copy the old
message from the `BEGIN` line on.

## Differences to the original

Three things differ on purpose:

- The original made a new cache for each run, and never removed any. This version reuses them.
- The original accepted a `+` before the branch in `push`, but ignored it. Here it forces the push.
- If your history deleted the prefix and added it again, the original put commits of your own
  history into the split. The same happened after a subtree that starts with an empty commit, and
  with branches that started right before an add. Here they stay out.

Some oddities stay, so that the results are the same:

- When trailers are read, a backslash in the message escapes the next character.
- `-S<key>` and `--onto` are split at blanks.
- An error while looking for the last squash doesn't stop a rejoin.

# License

GPL-2.0, see [COPYING](COPYING).
