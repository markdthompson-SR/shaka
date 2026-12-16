# Repository catalog

Use the local catalog to compare settings across projects and spot duplicate
chat-title prefixes. For example, a title like `SHOP PR #42 · Fix checkout`
identifies the project before the task name.

Ask your agent:

```text
Refresh the Shaka catalog for my repositories. Report duplicate prefixes
and compare their review and merge settings before proposing changes
```

The catalog lists repositories and duplicate prefixes. The agent compares each
repository's trusted review and merge settings and proposes changes through its PR.
The catalog does not synchronize settings or enforce unique prefixes.

Deleting the catalog does not change repository settings. Ask your agent to show
the catalog's location and entries before changing it.
