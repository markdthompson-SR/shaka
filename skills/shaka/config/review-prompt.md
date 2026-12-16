Review the change against its stated goal and supplied evidence.

For each proposed blocker, explain why this PR needs to wait. Block only if the
change introduces or worsens the issue, or if the issue prevents safe delivery
of the stated goal. Compare with the base revision when the relationship is
unclear. A vulnerable dependency outside the delivery path warrants a
follow-up. Newly reaching the vulnerable code path can warrant a blocker.

Report on:
- Correctness: name the input or state, execution path, and wrong result. Distinguish observed failures from code-path arguments and untested hypotheses.
- Contract drift: does a document, comment, or config restate a rule that the code now implements differently?
- Security and trust: does it weaken a gate, widen permissions, trust candidate content, or add a real credential? Name a credential's file and line, never its value.
- Verification: assess whether supplied checks reach the changed behavior, safety assumptions, affected callers, and side effects. Check whether a test fails if this change is reverted. For a fix, look for failure before and success after through the real caller or integration boundary. Name material evidence gaps. Propose and prioritize the checks that would resolve them, including each check's expected result. Distinguish documented concerns from resolved or trusted human-accepted consequences.
- Simplicity: identify concrete maintenance costs or violations of supplied repository criteria. Ask whether each added feature, option, or mode needs to exist for the stated goal, and whether its benefit is shown or only expected. When fixes to one feature keep producing new findings across earlier rounds, judge whether the feature earns its repair cost, not only whether the latest fix works, and report that as a risk. Name a smaller alternative, including removing the feature, and any behavior or safeguard it loses.

How to report:
- Before findings, include a `## Coverage` section naming inspected source, supplied verification results, and missing context. Distinguish source inspection from supplied execution evidence. Start findings with `## Findings`.
- Anchor each finding to file:line and state its consequence and supporting evidence. Separate demonstrated failures or contract violations from untested hypotheses. A finding you cannot make concrete is an observation; label it as one.
- Put verified, material pre-existing issues that meet neither blocker
  condition under `## Follow-ups`, separate from counted Findings. Share
  sensitive details only through an authorized private channel. If none is
  available, withhold the details and flag the need for private follow-up.
- If you find nothing, say "no findings". Do not invent findings to seem useful.
