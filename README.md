# About

![](res/vibecoded.svg) ![](res/version.svg)

`git st` manages subtrees. A *subtree* is a directory of your repository that has a second
repository of its own. `git st` copies commits between the two repositories:

- `add`, `merge` and `pull` copy commits from the second repository into the directory.
- `split` and `push` copy your commits to the directory into the second repository.

The files of a subtree are ordinary files. Everyone who clones your repository gets the files. Only
people who sync the two repositories need this tool. With submodules, everyone needs extra commands.

You can use `git st` to:

- **Publish a directory of a private repository**, such as a library or its documentation.
- **Use another project and change it in place.** Pull updates, and push your changes back.
- **Move a published library into another repository**, and keep publishing from there.
- **Extract a directory into a new repository**, with its history.

`git st` started as a bash version of git's own `git subtree` (from git 2.54). All commands and
options of `git subtree` still work, and give the same results. Git's tests for `git subtree` pass.
You can also use `git st` in a repository that used `git subtree` before. New in `git st`:

- **Fast splits.** `split` remembers earlier results, and only looks at new commits. On 400 commits,
  a split takes 0.2 s instead of 8 s.
- **No merge commits, if you like.** With `--detached`, your history stays a straight line. `split`
  still gives the same result on every clone.
- **Exact copies.** With `seal`, `split` can reproduce any given commit with the same hash.
- **Tags.** `push`, `pull` and the new command `fetch` can also copy tags.
- **Messages.** You can edit the messages of `add`, `merge` and `pull` in your editor.
- **Forced updates.** After you rewrote your history, you can force `split --branch` and `push`.

# Usage

You need Linux, bash 5, git and GNU coreutils. Detached merges need git 2.38 or newer.

To install the script, link or copy `git-st.sh` to a directory of your `PATH`, with the name
`git-st`. Git then finds the new command `git st`:

```sh
ln -s "$PWD/git-st.sh" ~/.local/bin/git-st
git st -h
```

This text uses these words:

| Word | Meaning |
|---|---|
| main repository | your repository with the directory |
| prefix | the path of the directory in the main repository, e.g. `vendor/lib` |
| subtree repository | the second repository. The files of the directory are at the root there. |
| split commit | the commit for the subtree repository that `split` makes from a commit of yours |
| trailer | a line like `Name: value` at the end of a commit message |

## Publish a directory

```sh
git st push --prefix=docs public main             # split docs/, and push the result

git st split --prefix=docs --branch=docs-public   # or in two steps
git push public docs-public:main
```

Every clone and every run gives the same split commits. So you can push again and again.

A rebase of your history changes the split commits too. Then you must force the update. Use
`--force` with `split --branch`, or a `+` with `push`:

```sh
git st push --prefix=docs public +main
```

## Use another project

```sh
git st add  --prefix=vendor/lib https://example.com/lib.git v1.2    # once
git st pull --prefix=vendor/lib https://example.com/lib.git v1.3    # get updates
git st push --prefix=vendor/lib https://example.com/lib.git my-fix  # send your changes
```

In between, change `vendor/lib` and commit as usual.

`add` and `pull` connect the whole history of the other project to yours. With `--squash`, you get
only one commit instead.

## Avoid merge commits

Normally, `add` and `pull` make merge commits. With `--detached`, they make commits with one parent:

```sh
git st add  --detached --prefix=vendor/lib https://example.com/lib.git v1.2
git st pull --detached --prefix=vendor/lib https://example.com/lib.git v1.3
git config subtree.detached true      # make it the default; --no-detached turns it off once
```

Such a commit is called a *detached commit*. The history of the other project stays out of yours.
The commit message holds the data that `split` and `push` need. So both commands also work in a
fresh clone.

Good to know:

- **Conflicts:** `pull` stops. Resolve the conflicts, then run `git add` and `git commit`.
- **Don't change files of the subtree in a detached commit**, e.g. with `git commit --amend`. Make a
  new commit instead. Otherwise the next `split` stops.
- **Don't replace the whole message**, e.g. with `git commit --amend -m`. Edit the message in the
  editor, and keep everything from the `BEGIN` line on. See [Changing a detached
  commit](#changing-a-detached-commit) for the details.
- **Limits:** `--squash` and `split --rejoin` don't work with detached commits. Git's own `git
  subtree` doesn't understand detached commits.
- **Size:** a message can hold up to 10 MiB of data. `subtree.detachedPackLimit` changes the limit.

## Move a published library into another repository

You have a published library, `lib`. From now on, you want to develop the library in the directory
`lib/` of another repository, `proj`. The published repository should stay as before. `git st push`
must continue the published history, with the same commit hashes.

### Without the old history

Maybe `proj` doesn't need the old history of `lib`. Then run one command in `proj`:

```sh
git st add --detached --prefix=lib https://example.com/lib.git main
```

`split` then gives the old commits of `lib`, followed by your new ones.

### With the old history

You need [git filter-repo](https://github.com/newren/git-filter-repo) for this. Clone `lib` as
`proj`, and move the files to `lib/` in all commits. For a `proj` that exists already, see
[below](#into-an-existing-repository) for the first two commands.

```sh
git clone --single-branch --no-tags https://example.com/lib.git proj
cd proj
git filter-repo --force --refs HEAD --path-rename :lib/
```

`--refs HEAD` limits the change to the current branch. Without this option, `filter-repo` rewrites
all branches and tags.

`filter-repo` also writes the list `.git/filter-repo/commit-map`. Each line has two hashes: a commit
of `lib`, and the new commit for `proj`. The commands below read this list.

A split of `proj` may not give the same commits yet, for two reasons:

- `split` skips commits that change nothing, such as an empty first commit and some merges.
- `split` can't restore signatures.

One such commit changes the hashes of all later commits. So *seal* the commits first. `seal` writes
the wanted commit of `lib` into the message of a commit. `split` then uses the wanted commit.

There are two ways to seal all commits. The first way is simpler. The second way also works if `lib`
has merges that had conflicts.

**With `git rebase`.** Rebase makes all commits again, one by one, and runs a small script after
each commit. The script finds the commit of `lib` in the list, and runs `seal`:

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
git st seal --prefix=lib "${line% *}"
EOF
git rebase --root --rebase-merges -x 'sh .git/seal.sh'
```

Rebase also repeats the merges, and stops at a merge that had conflicts. Rebase also stops if `seal`
finds other files than in the original merge. In both cases, run `git rebase --abort`, and use the
second way.

**With `git replace`.** This way repeats no merges, and works for every history:

```sh
# Seal each commit of the branch
git rev-list HEAD | grep -Ff - .git/filter-repo/commit-map | while read -r old new; do
    git checkout -q "$new" &&
        git st seal -q --prefix=lib "$old" &&
        git replace "$new" HEAD || break
done
git checkout main

# Write the history again, with the sealed commits in place of the others
git filter-repo --force --refs HEAD --preserve-commit-hashes --replace-refs delete-no-add
```

`seal` can't change a commit. Git can only make a new commit. But the next commit still has the old
commit as parent. `git replace <old> <new>` tells git: "whenever you read `<old>`, use `<new>`".
This note exists only in your clone. The last command writes the history again. After that, git
doesn't need the notes.

Check the result. Both commands must print the same hash:

```sh
git st split --prefix=lib
git ls-remote https://example.com/lib.git main
```

From now on, work in `proj` as usual, and publish the library from there:

```sh
git st push --prefix=lib https://example.com/lib.git main
```

#### Good to know

- **Sealing takes time**, about 3 minutes for 1000 commits.
- **You can seal fewer commits**, see [below](#seal-only-some-commits).
- **`origin` is still `lib`** in the new clone. Set the address of `proj` before you push: `git
  remote set-url origin <url>`.
- **You can still change authors, dates and messages** later. The split stays the same under two
  conditions: keep the messages from the `BEGIN` line on, and keep the files in `lib/`.
- **Use `--rebase-merges` when you rebase.** The split needs the merges. Git stops again at merges
  that had conflicts. Resolve the conflicts to the same files as before.

### Into an existing repository

For a `proj` that exists already, fetch `lib` as a new branch instead of the clone. Commit your
changes first, as `filter-repo` resets the files:

```sh
git fetch --no-tags https://example.com/lib.git main:lib-moved
git checkout lib-moved
```

Then go on with `git filter-repo` as above, and seal the commits. Write `lib-moved` instead of
`main` in the commands, except in `git ls-remote`. At the end, merge the branch:

```sh
git checkout main
git merge --allow-unrelated-histories lib-moved
```

Your other branches stay as before.

### Seal only some commits

Most commits split into the original commits without a seal. You can seal only the others. This is
faster, and most messages stay as before. But there is a price: you can't rebase the moved commits
later, or change the authors, dates or messages. A changed commit without a seal gets another hash.

These commits need a seal:

- **Empty commits and some merges.** `split` skips commits that change nothing.
- **Signed commits**, and commits with an old text encoding. `filter-repo` removes both.

This works only with `git replace`. A rebase changes the committer and the date of all commits after
the first sealed one. Then all these commits need a seal too.

```sh
git clone --single-branch --no-tags https://example.com/lib.git proj
cd proj
git filter-repo --force --refs HEAD --preserve-commit-hashes --path-rename :lib/

git rev-list HEAD | grep -Ff - .git/filter-repo/commit-map | while read -r old new; do
    # diff-tree prints the changed files, but nothing for merges
    if [ -z "$(git diff-tree --root --no-commit-id --name-only "$old")" ] ||
        git cat-file commit "$old" | grep -qE '^(gpgsig|encoding)'; then
        git checkout -q "$new" &&
            git st seal -q --prefix=lib "$old" &&
            git replace "$new" HEAD || break
    fi
done
git checkout main
git filter-repo --force --refs HEAD --preserve-commit-hashes --replace-refs delete-no-add
```

The first `filter-repo` has one more option here, `--preserve-commit-hashes`. Without this option,
`filter-repo` updates hashes in the text of messages. That changes commits without a seal. Check the
result as above.

## Choose the split commit yourself

You can also use `seal` for a single commit:

```sh
git st seal --prefix=lib <commit>
```

This makes HEAD a detached commit that says: "split me into `<commit>`". `split` then uses exactly
`<commit>`, with the author, dates, message and signature. This works even if HEAD changes nothing.

Two things must fit:

- **The files.** `<commit>` and the directory `lib/` in HEAD must have the same files. Otherwise
  `seal` refuses the commit.
- **The parents.** The parents of `<commit>` must be the split commits of HEAD's parents. Otherwise
  `split` prints a warning, and makes a copy. The copy has the same author, dates and message, but
  another hash and no signature.

## Tags

Both repositories can have a tag `v1`. So a tag of the subtree has two names:

- In the main repository, the name starts with the prefix: `lib/v1`. The tag is on one of your own
  commits, and means "`lib/`, as in this commit".
- In the subtree repository, the name is `v1`. The tag is on the split commit of your commit.

Make such tags with `git tag`. `git st` copies the tags between the repositories:

```sh
git tag -a lib/v1                                                          # on HEAD
git st push  --tags --prefix=lib https://example.com/lib.git main     # push it as v1
git st fetch --tags --prefix=lib https://example.com/lib.git          # get new tags
git st pull  --tags --prefix=lib https://example.com/lib.git main     # merge, and get tags
```

`git push --tags` sends the tags `lib/...` to the remote of the main repository, like all other
tags. The history of the subtree repository stays out, and every clone gets the tags.

Without `--tags`, `git st` copies no tags. `fetch` works like `git fetch`, and merges nothing.

Good to know about `push --tags`:

- **All tags in the history of the pushed commit are pushed.** Tags that the subtree repository has
  already are skipped.
- **A tag on another commit stops the push.** If the subtree repository has the same tag on another
  commit, nothing is pushed, not even the branch. A `+` forces only the branch.
- **After a rebase, move your tags.** The tags still point to the old commits. `push` skips such
  tags, and lists the names.
- **Signed tags need `--sign-tags`.** The old signature doesn't fit the split commit. With
  `--sign-tags`, your key signs the tag again.

Good to know about `fetch --tags` and `pull --tags`:

- **Each tag needs a commit of yours** with the tagged commit as split commit. If there are several,
  the oldest one gets the tag. If there is none, `fetch` only lists the tag. Maybe you haven't
  merged the tagged commit yet. Or a detached or squashed `pull` skipped the tagged commit.
- **Your existing tags don't move**, except with `--force`.
- **Signatures are removed**, with a warning.

More about tags:

- **Don't use plain `git fetch` for the subtree repository.** `git fetch` makes tags without the
  prefix, such as `v1`. To turn that off, run `git config remote.<name>.tagOpt --no-tags`.
- **`git describe` can find the tags `lib/...` too.** To skip these tags, add `--exclude 'lib/*'`.
- **You can put more text before the names.** `git config subtree.tagPrefix st/` gives `st/lib/v1`.
- **Forbidden characters are encoded.** The tags of `my lib/` start with `my%20lib/`.

## Edit messages

In a terminal, `add`, `merge` and `pull` open your editor for the message, like `git merge`. To turn
the editor off, use `-m` or `--no-edit`, or set `GIT_MERGE_AUTOEDIT=no`. `--edit` always opens the
editor.

An empty message cancels the command, and nothing changes. The trailers are added after you save.
After conflicts, `git commit` opens the editor instead.

## The cache

`split` keeps the results in `subtree-cache/` in the git directory. All worktrees share this
directory. Old results expire 30 days after the last split. These commands control the cache:

```sh
git st split --prefix=docs --no-cache       # split everything again
git st drop-cache [--prefix=<prefix>]       # remove the cache of one subtree, or of all
git config 'gc.refs/subtree-cache/*.reflogExpireUnreachable' never   # keep the results forever
```

## The version

`git st version` prints the version of the script. The command also works outside of a repository.

## Options

| Option | Commands | Effect |
|---|---|---|
| `-P`, `--prefix=<prefix>` | all | the directory of the subtree |
| `-q`, `--quiet`, `-d`, `--debug` | all | less or more output |
| `-S[<key-id>]`, `--gpg-sign[=<key-id>]` | all | sign the new commits |
| `-b`, `--branch=<branch>` | split | create or update a branch with the result |
| `-f`, `--force` | split, fetch | update `--branch` even if the branch loses commits; move tags |
| `--onto=<commit>` | split | continue a history that came in without `add` |
| `--annotate=<text>` | split | put text before the messages of split commits |
| `--rejoin` | split | merge the result back into your history |
| `--ignore-joins` | split | ignore earlier `--rejoin` merges |
| `--no-cache` | split | split everything again |
| `--allow-modified` | split | accept detached commits whose subtree was changed |
| `--squash` | add, merge, pull | merge one commit instead of the history |
| `--detached` | add, merge, pull | make no merge commit |
| `-m`, `--message=<message>` | add, merge, pull | the commit message |
| `-e`, `--edit`, `--no-edit` | add, merge, pull | edit the message, or don't |
| `--tags` | push, pull, fetch | copy the tags too |
| `--sign-tags` | push | sign the signed tags again |
| `<commit>` | seal | the commit that HEAD should split into |
| `--stdout` | unpack | print the pack of a detached commit |

`push` also takes the options of `split`. With `--rejoin`, `split` and `push` also take the options
of `add` and `merge`, except `--edit`.

To run the tests: `tests/bash_unit tests/test-*.sh`. The tests need git. The signing tests also need
gpg.

# How it works

This part is for people who want to change the script, or to know the reasons behind the design.

```mermaid
flowchart LR
    sub[(subtree repository<br>files at the root)] -- "add / merge / pull" --> main[(main repository<br>files in the prefix)]
    main -- "split / push" --> sub
```

The commits of the two repositories have names in the code and in this text:

| Name | Meaning |
|---|---|
| main commit | a commit of the main history, with the files in the prefix |
| subtree commit | a commit of the subtree history, with the files at the root |
| split commit | the subtree commit that `split` finds or makes for a main commit |
| detached commit | a main commit that adds or merges a subtree commit, but has only one parent |

Commits of `git st` have trailers. Later commands read the trailers to learn what happened before:

| Commit | Subject | Trailers |
|---|---|---|
| add | `Add 'dir/' from commit '<commit>'` | `git-subtree-dir`; `git-subtree-mainline`: HEAD before; `git-subtree-split`: the added subtree commit |
| squash | `Squashed 'dir/' content from commit <commit>` | `git-subtree-dir`; `git-subtree-split`: the squashed subtree commit |
| rejoin | `Split 'dir/' into commit '<commit>'` | `git-subtree-dir`; `git-subtree-mainline`: the main commit that was split; `git-subtree-split`: the split commit |
| detached | any | `git-subtree-dir`, `git-subtree-parent`, `git-subtree-commit`, `git-subtree-tree`, see [Detached commits](#detached-commits) |

## Code layout

The name of a function shows the place in the script:

- **`gst.<command>`** is a command. For example, `git st split` runs `gst.split`.
- **`gst.<namespace>.<name>`** is a function in a namespace. Each namespace is a section of the
  script.
- **`gst.<namespace>.__<name>`**, with two underscores, is private. Only functions of the same
  namespace use a private function.

Each command has a namespace of the same name for the helpers, such as `gst.split.*`. The commands
are `add`, `split`, `merge`, `fetch`, `pull`, `push`, `unpack`, `seal`, `drop_cache` and `version`.
Several commands share the other namespaces:

| Namespace | Content | Main functions |
|---|---|---|
| `gst.args` | read and check the options | `gst.args.normalize`, `gst.args.parse` |
| `gst.util` | helpers without git | `gst.util.get_temp_dir` |
| `gst.git` | questions to git, and small changes | `gst.git.resolve_commit`, `gst.git.get_directory_tree`, `gst.git.edit_message` |
| `gst.state` | what a split knows about the commits | `gst.state.store_split_commit`, `gst.state.get_split_commits` |
| `gst.cache` | keep the split commits for the next split | `gst.cache.load`, `gst.cache.save`, `gst.cache.remove_old` |
| `gst.trailers` | read the trailers of adds, squashes and rejoins | `gst.trailers.read_earlier_splits`, `gst.trailers.find_latest_squash` |
| `gst.message` | write and read the messages of detached commits | `gst.message.write`, `gst.message.write_pack`, `gst.message.find_detached_commits` |
| `gst.restore` | unpack missing subtree commits from messages | `gst.restore.merged_commits` |
| `gst.shallow` | tell git about missing history | `gst.shallow.update_marks` |
| `gst.carried` | reproduce the split commits in messages | `gst.carried.use`, `gst.carried.replace_tree` |
| `gst.squash` | make squashes | `gst.squash.create` |
| `gst.tags` | translate tags between the repositories | `gst.tags.map_main_to_split_commits`, `gst.tags.write_object` |

A few functions have no namespace. `gst.main` runs the command. `gst.inf`, `gst.wrn`, `gst.err`,
`gst.dbg` and `gst.progress` print messages. `gst.crt` prints an error, and ends the script.

Functions get all data as arguments. Two dicts have so many readers that functions get the *name* of
the dict:

- `opts` of `gst.main` has all options. The key `dir` has the prefix without `./` and without a
  slash at the end.
- `split_state` of `gst.split` has everything that a split knows. The comment at the top of the
  section `gst.state` lists the keys.

Only the log uses global variables: `log_quiet`, `log_debug` and `indent`.

## Option parsing

```mermaid
flowchart LR
    A["arguments"] --> B["git rev-parse<br>--parseopt"] --> C["find the command<br>and --rejoin"] --> D["allowed groups<br>of options"]
    D --> E["store<br>each option"] --> F["check prefix and<br>combinations"] --> G["gst.(command)"]
    E -- option of another command --> X[["error"]]
```

1. `gst.args.normalize` passes the arguments to `git rev-parse --parseopt`. Git checks the
   arguments, and prints a standard form.
2. `gst.args.parse` looks for the command and for `--rejoin`. Both decide which groups of options
   are allowed. `gst.args.__get_allowed_groups` lists the groups of each command.
3. `gst.args.__store_option` stores each option in the dict, and stops at an option of another
   command.
4. `gst.main` checks the prefix and the combinations of options, and runs the command.

## add

```mermaid
flowchart LR
    A["commit, or<br>repository + ref"] -- fetch --> C{"--squash?"}
    C -- yes --> F["make a squash of<br>the subtree commit"] --> D
    C -- no --> D["write the<br>message"]
    D --> E["put the files<br>into the prefix"] --> G["commit, parents:<br>HEAD, and the subtree<br>commit or the squash"]
```

The new commit has two parents: HEAD and the subtree commit.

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

With `--squash`, the second parent is a *squash*. A squash has the files of the subtree commit, but
not the history. The next squash has the last squash as parent. So all squashes form a small history
of their own.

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

The message is written before any file changes. If you cancel in the editor, everything stays as
before.

## merge and pull

`pull` fetches, and then merges. `merge` runs `git merge --no-ff -Xsubtree=<prefix>`. This option
tells git to merge the files of the subtree commit into the prefix.

```mermaid
flowchart LR
    A["subtree commit"] --> B{"--squash?"}
    B -- no --> M["git merge -Xsubtree"]
    B -- yes --> C["find the<br>latest squash"] --> D{"same subtree<br>commit?"}
    D -- yes --> Z[["nothing to do"]]
    D -- no --> E["new squash, parent:<br>the latest squash"] --> M
```

Without `--squash`, the merge brings in the new subtree commits, here `s3`:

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

With `--squash`, the merge brings in one commit with the changes from `s2` to `s3`:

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

`gst.trailers.find_latest_squash` looks for the latest squash in the history of HEAD. A rejoin
counts too: the split commit of the rejoin is then the latest squash.

## split

`split` goes through the main history, from old to new. A main commit that changes the prefix gets a
new split commit with only the files of the prefix. Any other main commit gets the split commit of
the parent.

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

In this example, the result is `s1, s2, change lib, change lib 2`. The split commit of the add is
`s2`, the added subtree commit. `change main` doesn't touch `lib/`, and gets no split commit of its
own.

A split has three parts. The first part, `gst.split.read_history`, reads what the history tells
already:

```mermaid
flowchart LR
    A["detached commits:<br>merged commits and<br>carried split commits"] --> B["--onto:<br>subtree history"] --> C["trailers of adds,<br>squashes and rejoins"]
```

The second part, `gst.split.run_with_cache`, finds the split commits of all other commits:

```mermaid
flowchart LR
    A["load the<br>cache"] --> B["list the<br>new commits"] --> C["split each<br>commit"] --> D["save the<br>cache"]
```

The third part, in `gst.split`, uses the result:

```mermaid
flowchart LR
    H{"--rejoin?"} -- yes --> I["add or merge the<br>split commit"] --> J{"--branch?"}
    H -- no --> J
    J -- yes --> K["create or move<br>the branch"] --> L["print the<br>split commit"]
    J -- no --> L
```

### Split one commit

`gst.split.__split_commit` splits one main commit. A parent without a split commit is split first.

```mermaid
flowchart LR
    A["commit"] --> B{"split<br>already?"}
    B -- yes --> Z[["done"]]
    B -- no --> C["split the parents<br>first, if needed"] --> E{"has the<br>prefix?"}
    E -- yes --> G["make a split commit<br>with these files"]
    E -- no --> F{"after commits<br>with the subtree?"}
    F -- yes --> T["make a split commit<br>without files"]
    F -- no --> N["no split commit,<br>or the commit itself"]
```

A commit without the prefix can be one of three things:

- **A main commit before the subtree.** No parent has a split commit. The commit gets none either.
- **A main commit that deleted the subtree.** The split commit has no files. So the deletion shows
  in the split history too.
- **A subtree commit.** Adds and merges connect the subtree history to the main history. Such a
  commit is its own split commit. `gst.split.__is_subtree_commit` recognizes these commits: a parent
  is its own split commit, or has the same files at the root.

`gst.split.__make_split_commit` has three sources for a split commit:

```mermaid
flowchart LR
    A["files and<br>split parents"] --> S{"carried split<br>commit?"}
    S -- yes --> R["use the carried<br>split commit"]
    S -- no --> B{"parent with the<br>same files?"}
    B -- no --> C["copy the main commit:<br>author, dates, message"]
    B -- yes --> D{"would history of<br>another parent<br>get lost?"}
    D -- yes --> C
    D -- no --> E["reuse<br>the parent"]
```

Only detached commits have a [carried split commit](#detached-commits). A copy keeps the author, the
dates and the message of the main commit. `--annotate` puts text before the message. The same input
always gives the same hash.

### Earlier results in the history

`gst.trailers.read_earlier_splits` reads the trailers of earlier adds, squashes and rejoins. The
trailers tell the split commits of some commits:

```mermaid
flowchart LR
    A["search the history<br>for trailers"] --> B{"has<br>git-subtree-mainline?"}
    B -- "no: squash" --> C["store the split commit<br>of the squash"]
    B -- "yes: add or rejoin" --> D["store the split commit<br>of the mainline commit"]
    D --> E["leave out the<br>history before"]
```

The mainline commit of an add is special: that commit has no prefix yet. So the commit gets no split
commit. Otherwise a branch from there would seem to delete the subtree.

With `--ignore-joins`, `split` reads only adds.

### The cache

A split commit depends on three things: the main commit, the split commits of the parents, and the
options. All three have a fixed hash. So a result stays valid forever. A rebase makes new main
commits with new hashes, and `split` handles these as new commits.

```mermaid
gitGraph
    commit id: "c1"
    commit id: "c2" tag: "tip of split 1"
    commit id: "c3"
    commit id: "c4" tag: "split 2"
```

In this example, the second split handles only `c3` and `c4`. A full split gives the same result.

Each cache is a directory `subtree-cache/<options>-<mappings>/`:

- `<options>` is a hash of the options that change the result: the prefix, `--annotate`, `-S`,
  `--onto` and `--ignore-joins`. The major version of the script is also in the hash. For example,
  version 1.0 doesn't use the caches of version 0.1.
- `<mappings>` is a hash of the split commits that `--onto` and the trailers give.

The directory has these files:

| File | Content |
|---|---|
| `map` | `<commit> <split commit>`, one pair per line |
| `notree` | commits without the subtree |
| `tips` | commits that earlier splits started from. The next split skips the history of these commits. |
| `prefix` | the prefix, for `drop-cache` |

```mermaid
flowchart LR
    A["find the<br>directory"] --> B["load entries whose<br>commits still exist"] --> C["split the commits<br>that no tip has in<br>its history"]
    C --> D["save the files<br>and the ref"] --> E["remove<br>old caches"]
```

How long results are kept:

- **Protection from git.** `git gc` deletes commits without any reference. So each cache has a ref,
  `refs/subtree-cache/<name>`. The reflog of the ref lists the split commits. The ref itself points
  to an empty tree. So `git log --all` doesn't show the split commits.
- **Expiry.** The entries of the reflog expire after `gc.reflogExpireUnreachable`, 30 days by
  default. Then `git gc` deletes the split commits, and the next split makes the commits again.
- **Tips.** `gst.cache.__find_tips_to_save` keeps only tips that are still on a branch or a tag. A
  tip in the history of another tip isn't needed either.
- **Old caches.** For the same options, the cache in use and the 3 newest others stay. Any cache
  without use for 90 days is removed. This includes the caches of git's own script.
- **Remove everything now.** Run `git st drop-cache`, then `git gc --prune=now`. With `--prefix`,
  `drop-cache` also removes caches of older versions, as these don't name the prefix.
- **Keep the files, but free the commits.** Run `git reflog expire --expire-unreachable=now --all`
  instead of `drop-cache`.

### --onto

`--onto=<commit>` is for a subtree that came in without `add`, e.g. with `git merge -s subtree` or
`git read-tree --prefix`. Then no trailer names the subtree commits. `--onto` tells `split`: the
given commit and all commits before are subtree commits.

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

Without `--onto`, `split` would start a new history. The first commit would be a copy of the merge.

### --rejoin

`--rejoin` merges the split commit back into the main history. The trailers of the merge tell the
next split where to start. The cache does the same, so you rarely need `--rejoin`. The first rejoin
works like an add. Later rejoins work like a merge.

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

`push <repository> [+][<commit>:]<branch>` splits `<commit>`, or HEAD, and pushes the split commit
to `<branch>`. Git refuses the push if the remote branch has other commits. A `+` forces the push.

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

In the main repository, a tag of the subtree points to a main commit. In the subtree repository, the
tag points to the split commit of the main commit:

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

`lib/v1` must not point to `s1`. Otherwise `git push --tags` would send the whole subtree history to
the remote of the main repository.

`gst.tags.map_main_to_split_commits` finds the split commits of all main commits. The function runs
a split, and reads the result. A split skips the history before a rejoin. So the function runs
another split for the newest main commit without a result, until all main commits have one.

`gst.push.__make_tag_refspecs` prepares a push:

```mermaid
flowchart LR
    A["tags lib/* in the<br>pushed history"] --> B["split commit<br>of each tag"] --> C{"same tag in<br>the subtree<br>repository?"}
    C -- "on the same commit" --> D[["skip"]]
    C -- "on another commit" --> E[["stop"]]
    C -- no --> F["translate<br>the tag"] --> G["push the branch and<br>all tags, or nothing"]
```

There are three kinds of tags:

- **A lightweight tag** is only a name for a commit. Git pushes `<split commit>:refs/tags/v1`.
- **An annotated tag** is an object with a commit, a name, a tagger, a date and a message.
  `gst.tags.write_object` writes a new object with the split commit and the name `v1`. The rest
  stays the same. So the tag has the same hash again after the way to your repository and back.
- **A signed tag** needs `git tag -s`. This command always creates a tag too, and your repository
  may have a `v1` already. So `gst.push.__write_signed_tag_object` runs the command in an empty
  temporary repository. That repository uses the objects and the signing settings of yours.

`gst.fetch.tags` works the other way round. For each tagged commit, the function looks up the oldest
main commit with that split commit.

A name can have two meanings: `lib/sub/v1` can be the tag `sub/v1` of `lib/`, or the tag `v1` of
`lib/sub/`. If the history has trailers of a subtree `lib/sub`, `push` takes the second meaning.

## Detached commits

```mermaid
gitGraph
    commit id: "m1"
    commit id: "Add 'lib/' (detached)" tag: "parent s2 + pack"
    commit id: "change lib"
    commit id: "Merge 'lib/' (detached)" tag: "parent s3 + pack"
```

A merge commit gives `split` two things: a link to the subtree commit, and the subtree commit
itself. A detached commit has both in the message:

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
| pack | the two commits named below, and the files that the main commit lacks |
| `git-subtree-dir` | the prefix |
| `git-subtree-parent` | the *merged commit*: the subtree commit that was added or merged |
| `git-subtree-commit` | the *carried split commit*: the split commit of the detached commit itself |
| `git-subtree-tree` | a hash of the files in the prefix, to notice later changes |

### What split does with detached commits

```mermaid
flowchart LR
    A["find detached<br>commits"] --> B{"merged commit<br>missing?"}
    B -- yes --> C["unpack the merged<br>commit from<br>the message"] --> D
    B -- no --> D["update the<br>shallow marks"] --> E["split, with the merged<br>commit as a parent"]
```

1. **Find.** `gst.message.find_detached_commits` searches the history for the trailers.
2. **Restore.** A fresh clone lacks the merged commits. `gst.restore.merged_commits` unpacks the
   missing commits from the messages. The packs go to a temporary directory first, for a check. So a
   damaged pack can't harm your repository.
3. **Mark.** The history of a restored commit is missing. `git fsck` and `git gc` would fail. So
   `gst.shallow.update_marks` lists the commit in `.git/shallow`, like `git clone --depth`. Later,
   `git fetch --unshallow <subtree repository>` can bring the history. Then the next split removes
   the mark. A plain fetch doesn't get the history.
4. **Check.** `gst.message.check_sealed_tree` compares the files in the prefix with
   `git-subtree-tree`. `split` stops if the files differ. Commits in the cache aren't checked again.
5. **Split.** The merged commit counts as a second parent. If there is a carried split commit,
   `gst.carried.use` takes that commit.

The carried split commit fits only if the files and the parents are still the same. Otherwise
`split` makes a copy without the signature. If the parents changed, `split` also prints a warning,
but only once. `--annotate` always makes a copy.

Split commits never get the pack, `git-subtree-commit` or `git-subtree-tree` in the message.

### What the commands write

- **`add`** writes only `git-subtree-parent`, and no `git-subtree-commit`. The split commit of a
  detached add is the merged commit. The pack takes about 250 bytes.
- **`merge` and `pull`** split HEAD first. Then `git merge-tree` merges the split commit with the
  subtree commit. The merged files replace the files in the prefix. If both sides had changes, the
  message gets a `git-subtree-commit`. So the split stays the same if you change the message or the
  author later.
- **`merge` and `pull` with conflicts** can't know the final files. So the message has no
  `git-subtree-commit` and no `git-subtree-tree`. After your `git commit`, you can add both:

  ```sh
  git st seal --prefix=lib "$(git st split --prefix=lib)"
  ```

- **`seal`** updates the message of HEAD after you changed the files in the prefix. The carried
  split commit is replaced by a copy with the new files, without the signature. If HEAD isn't
  detached, `seal` does nothing. So `git rebase --exec` can run `seal` for every commit.
- **`seal <commit>`** makes `<commit>` the carried split commit of HEAD.
- **`unpack [--prefix=<prefix>] [<commit>...]`** restores the merged commits from the messages. You
  rarely need this command, as `split` does the same. `unpack --stdout <commit>` prints the pack.

### Details

- **The pack isn't a trailer**, because git reads long trailers slowly: 13.8 s for 10 MB. The number
  in the `BEGIN` line is the length of the text. A script can skip the text with this number.
- **Size.** A pack above 1 MiB gives a warning. A pack above `subtree.detachedPackLimit` (10 MiB)
  gives an error. Up to this limit, the usual git commands stay below a second.
- **Speed.** The first split in a fresh clone with 100 detached merges takes about 3 s more. Later
  splits are as fast as usual. A split searches the history four times. Every 10 MB of packs add
  about 0.1 s to each search.
- **Carried split commits stay out of the repository at first.** The parents may not exist yet. So
  the commits go to a temporary directory. `split` stores each commit after the parents.
- **Squashed detached commits** count as one commit. `split` uses the last pack and the last
  trailers.
- **Git's own `git subtree`** can't split detached adds in a fresh clone. Detached merges look like
  ordinary commits there. A push of such a split is rejected.

## Changing a detached commit

You can change commits later, e.g. with `git commit --amend` or a rebase. The effect on the split
depends on the change:

| Change | Detached add | Detached merge |
|---|---|---|
| Files outside the prefix | no effect | no effect |
| Subject, text, author, date | no effect | no effect; after conflicts: **new split commits** (1) |
| Files in the prefix | **split stops** | **split stops** |
| The pack | no effect here, **split stops** in fresh clones (2) | the same |
| `git-subtree-commit` removed | no effect | the split commit gets the current message and author |
| `git-subtree-dir` or `git-subtree-parent` removed, or the whole message replaced | **link lost, no warning** | **link lost, no warning** |

1. After conflicts, a merge has no `git-subtree-commit`, unless you added the trailer with `seal`.
   New split commits are no problem before the first push. After a push, the next push is rejected.
2. The split works if the clone has the merged commit from another source.

`push`, `merge --detached` and `pull --detached` also run a split, and stop in the same cases.

The graphs below show the important cases:

- `subtree` is the history of the subtree repository.
- `split before` is the split history that you pushed already.
- `split now` is the result of the next split. `(new)` marks split commits that aren't pushed yet.

### After an add

You added `s2`, and then changed the subtree in `C`.

**1. You make a new commit `fix`.** This is the right way. The split history grows by one commit:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    commit id: "fix"
    checkout subtree
    branch "split before"
    commit id: "C (split)" tag: "pushed"
    branch "split now"
    commit id: "fix (split)"
```

**2. You amend the add with `fix`.** The split stops. You can accept the change with `seal` or
`--allow-modified`. But the files of the add then differ from `s2`. So the add gets a new split
commit. All later split commits are new too, and the next push is rejected:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add + fix" tag: "detached: s2"
    commit id: "C"
    checkout subtree
    branch "split before"
    commit id: "C (split)" tag: "pushed"
    checkout subtree
    branch "split now"
    commit id: "Add + fix (new)"
    commit id: "C (new)"
```

**3. You remove the trailers.** The link to `s2` is lost. The split starts a new history without any
commit of the subtree repository. There is no warning, but the next push is rejected:

```mermaid
gitGraph
    branch subtree
    checkout main
    branch "split now" order: 3
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "no trailers"
    commit id: "C"
    checkout subtree
    branch "split before" order: 2
    commit id: "C (split)" tag: "pushed"
    checkout "split now"
    commit id: "Add (new root)"
    commit id: "C (new)"
```

### After a merge

You merged `s3` later, and then committed `D`. The split history now has a merge too, of your last
split commit and `s3`.

**1. You make a new commit `fix`.** Again, the split history grows by one commit:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    checkout subtree
    branch "split before"
    commit id: "C (split)"
    checkout subtree
    commit id: "s3"
    checkout main
    commit id: "Merge" tag: "detached: s3"
    commit id: "D"
    commit id: "fix"
    checkout "split before"
    merge subtree id: "Merge (split)"
    commit id: "D (split)" tag: "pushed"
    branch "split now"
    commit id: "fix (split)"
```

**2. You amend the merge with `fix`.** The split stops. You can accept the change. The split commits
before the merge stay the same. The split commits of the merge and of all later commits are new, and
the next push is rejected:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    checkout subtree
    branch "split before"
    commit id: "C (split)"
    branch "split now"
    checkout subtree
    commit id: "s3"
    checkout main
    commit id: "Merge + fix" tag: "detached: s3"
    commit id: "D"
    checkout "split before"
    merge subtree id: "Merge (split)"
    commit id: "D (split)" tag: "pushed"
    checkout "split now"
    merge subtree id: "Merge + fix (new)"
    commit id: "D (new)"
```

A new message or author for a merge with conflicts has the same effect. But the split doesn't stop
in this case.

**3. You remove the trailers.** The link to `s3` is lost. The split history has the changes of `s3`
in an ordinary commit instead of a merge, and the next push is rejected. The next merge doesn't know
that `s3` was merged already:

```mermaid
gitGraph
    branch subtree
    checkout main
    commit id: "m1"
    checkout subtree
    commit id: "s1"
    commit id: "s2"
    checkout main
    commit id: "Add" tag: "detached: s2"
    commit id: "C"
    checkout subtree
    branch "split before"
    commit id: "C (split)"
    branch "split now"
    checkout subtree
    commit id: "s3"
    checkout main
    commit id: "Merge" tag: "no trailers"
    commit id: "D"
    checkout "split before"
    merge subtree id: "Merge (split)"
    commit id: "D (split)" tag: "pushed"
    checkout "split now"
    commit id: "Merge (no merge)"
    commit id: "D (new)"
```

### If split stops

- **You changed the subtree by accident:** move the change into a new commit.
- **You changed the subtree on purpose, or in a rebase:** run `seal`. This changes the commit and
  all later commits:

  ```sh
  git st seal                                 # for the last commit
  git rebase --exec 'git st seal' <commit>^   # for <commit> and all after it
  ```

- **You can't change the commit anymore**, because the commit is published: accept the change. In a
  fresh clone, you may need the subtree commits first. Run `git fetch <repository> <ref>` for that.

  ```sh
  git st split --prefix=vendor/lib --allow-modified
  ```

Without the trailers, `split` can't help. Find the old commit with `git reflog`, or copy the old
message from the `BEGIN` line on.

## Differences to git subtree

"The original" is git's own `git subtree`. These things differ on purpose:

- **The cache.** The original made a new cache for each run, and never removed any.
- **A `+` before the branch in `push`.** The original ignored the `+`. Here, a `+` forces the push.
- **A deleted subtree.** Your history can delete the prefix and add the prefix again. The original
  then put main commits into the split history. The same happened with a subtree that starts with an
  empty commit, and with branches from right before an add. Here, main commits stay out.
- **Backslashes in trailers.** The original dropped a backslash in a trailer. Here, it stays.
- **Blanks in `-S<key>`.** The original split the value at blanks. Here, the value stays whole.
- **An error in `--rejoin`.** If the original couldn't read the latest squash, the rejoin went on
  with an add. Here, the command stops.

Two oddities stay, so that the results are the same:

- A backslash in the name of an author or committer is dropped in split commits.
- The value of `--onto` is split at blanks.

# License

GPL-2.0, see [COPYING](COPYING).
