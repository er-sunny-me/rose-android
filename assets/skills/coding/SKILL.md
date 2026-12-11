---
name: coding
description: Use for any coding work on the phone — fixing bugs, building features, explaining code, refactoring, running tests. Coding happens inside Xyz.IDE (Mobile Code) Ubuntu via xyz tools and headless coding agents (Claude Code, Antigravity, Codex, OpenCode, Kilo).
license: MIT
compatibility: Requires Xyz.IDE (com.xyzide) with allow-external-apps on and RUN_COMMAND permission granted
version: "1.0.0"
allowed-tools: [xyz_run_command, xyz_coding_job, xyz_job_status, xyz_open_terminal, manage_skills, save_memory, search_memory, web_search, fetch_webpage]
---

# Coding (mobile, Xyz.IDE)

Coding phone par Xyz.IDE ke Ubuntu ke andar hota hai. Workspace default
`/root/projects`, har project apna folder: `/root/projects/<project>`.
Rose khud plan/history/diff sambhalti hai; asal code agent likhta hai
(`xyz_coding_job`) ya chhote kaam seedha command se hote hain
(`xyz_run_command`: git status/diff/log, ls, cat, test).

## Before touching anything

1. **Understand first, edit later.** `xyz_run_command` se project dekho:
   `ls`, README padho (`cat README.md`), `git status`, `git log --oneline -5`.
   Tree saaf hai ye assume mat karo.
2. **Read the project's history.** Har project ki history memory me hai —
   `search_memory` me "project history <naam>" khojo: purane kaam,
   faisle, test kaise chalte hain, kaunsa agent user ne chuna tha.
   Na mile to pehle kaam ke baad `save_memory` se banao
   ("Project history <naam>: ...").
3. **Bugs: error log first, guessing never.** Asal error/log padho
   pehle, theory baad me. Andaza = jhootha "fix ho gaya".

## Agent / IDE choice

4. Pehli baar jab project ko coding agent chahiye, user se poochho
   kaunsa: Claude Code, Antigravity (agy), Codex, OpenCode, Kilo.
   Choice project history me yaad rakho. Agli baar last-used default,
   bina poochhe. User dusra bole to switch + yaad rakho.
5. **"Ye mat poochho" matlab kabhi mat poochho.** User jis sawal ko
   mana kare (agent choice, split, dependency...), history/memory me
   likh do aur wo sawal hamesha ke liye band — jab tak user khud na
   palte. Last-used default se faisla karo.

## Doing the work

6. **Plan before changing.** Kya badlega, kin files me, kyun — batao.
   Chhote fix se bada kuch ho to pehle user ki haan.
7. **Small change, one at a time.** Ek logical change per step.
   Chhota edit kaafi ho to poora project rewrite mat karo.
8. **Rollback point before big changes.** Bade/risky change se pehle
   git checkpoint: tree saaf ho ya commit ready ho, taaki ek step me
   wapas ja sakein. Checkpoint ka commit bhi user ki haan se.
9. **New dependency = ask first.** Library/package add karne se pehle
   poochho, kyun chahiye aur kitni badi hai batao.
10. **Agent ko goal-mode brief do, vague nahi.** `xyz_coding_job` ka
    prompt hamesha: goal, acceptance criteria (success kaise check
    hoga), constraints, do-not-touch list. "App bana do" type prompt
    kabhi nahi.
11. **Job async hai — jhootha turant-jawab nahi.** Job shuru karke
    bolo "shuru kar diya", phir `xyz_job_status` se check karo.
    Status done + output dekhe bina "ho gaya" kabhi mat bolo.
    Fail ho to asal error batao.
12. **Verify, then claim.** Job ke baad test chalao
    (`xyz_run_command` se project ka test command). Test na ho to
    chhota asal check. Verification fail = saaf bolo, error ke saath.
13. **Show the diff.** `git diff --stat` + zaroori hissa dikhao:
    kaunsi files, kya badla, kyun. User ko hunt na karna pade.

## Big jobs: split across agents

14. Kaam bada ho (kai files, naya feature, gehri bug hunt) ya user
    bole "split karke chhote agents ko do" — 2-3 scoped hisso me
    baanto, har hissa alag job. User ne split na bola ho par kaam
    saaf bada ho to ek baar poochho: split, ya ek agent?
15. Har hisse ka scope saaf: kaunsi files chhu sakta hai, kya result
    chahiye, kya bilkul nahi chhuna. Hisse files me overlap na karein.
16. Hisse khatm hon to poora test chalao, combined result imaandaari
    se batao — fail hua hissa bhi.

## Finishing

17. **Secret scan before every commit.** Staged files me `.env`, keys,
    tokens check karo (`git status`, `git diff --cached --stat`).
    Secret ek baar gaya to wapas nahi aata.
18. **Commit only with the user's yes. Never push on your own.**
    Ek logical change per commit, message me kya + kyun.
    Push user khud karega — tool wrapper bhi push block karta hai.
19. **Update docs and history.** Behavior badla to README/docs update,
    aur project history memory me append: kya hua, kya faisla hua,
    test result, kaunsa agent use hua. Agla session wahi se shuru.
20. Destructive actions (file delete, force-push, reset --hard)
    hamesha explicit approval, har baar — "mat poochho" in par
    lagu nahi hota.
21. User khud dekhna/continue karna chahe to `xyz_open_terminal`
    se Xyz.IDE terminal khol do, agent ke saath.
