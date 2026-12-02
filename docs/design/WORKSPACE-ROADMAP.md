# Digital workspace follow-through

The next release work belongs to the universal viewer. Fix or formally scope Android video on physical hardware, write a supported-format and platform matrix, complete notices and signing, and verify native memory and 16 KiB compatibility. The BRISK workspace roadmap follows those gates.

| Future module | Required decisions and prerequisites | First measurable increment |
| --- | --- | --- |
| Local conversion | Choose a narrowly supported, redistributable offline engine. Design save-as and cancellation. | Convert a fixture locally and verify the input stays byte-identical. |
| Metadata editing | Agree on writable formats and permissions. Require explicit edits, previews and safe export. | Round-trip a representative file with the requested metadata change and no payload damage. |
| Downloading | Set an explicit user-requested network and save policy. Design cancellation, progress and a permission review. | Download a known test file to a user-selected location with visible progress and cancel behavior. |
| Private Space | Review the threat model, key storage and recovery, locking, migration and deletion. | Independently verify a prototype on physical devices before describing the feature as protected. |
| Network locations and cloud | Define opt-in credentials and sync boundaries, conflict behavior, and offline fallback. | Validate one provider on test data after explicit authorization and privacy review. |
| Document editing | Select a supported format and engine. Assess fidelity, undo, and exports before modifying originals. | Open, edit and save a copy of a test document while preserving the source. |
