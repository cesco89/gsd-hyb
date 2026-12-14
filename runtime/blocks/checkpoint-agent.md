> **GSD-HYB checkpoints — when you stop before the plan is done.** That is: a `checkpoint:*` task,
> a Rule 4 decision (for example a package that is not in the plan's `deps:`), or `blocked`.
> 1. Write `.gsd/phases/<phase>/<n>-CHECKPOINT.md` (`<n>` as in `<n>-PLAN.md`): a frontmatter with
>    `phase`, `plan: <n>`, `status: open`, `type` (decision, human-verify, human-action or blocked)
>    and `commit` (the output of `git rev-parse --short HEAD`), then your full "CHECKPOINT REACHED"
>    block: completed tasks with their commits, the current task, what stops it, and the options
>    with what each costs. Do not commit this file.
> 2. Return `status: checkpoint` (or `blocked`) and `checkpoint: <that path>` in your compact result.
>
> When your invocation has `continuation: <path>`, or `.gsd/phases/<phase>/<n>-CHECKPOINT.md` exists
> for your plan without `status: resolved` (look before any other work, even without that line),
> it is your continuation file: read it before anything else. If its
> `status:` is not `answered`, do no work: return `status: checkpoint` with the same path. Otherwise
> check its commits with `git log --oneline`, do not redo those tasks, and continue from the task
> that stopped, applying the user's answer under `## Answer`. If you stop again, rewrite the file
> as in step 1 and keep the earlier answers at its end, under `## Earlier answers`.
