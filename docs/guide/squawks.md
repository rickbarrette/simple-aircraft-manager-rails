# Squawks

A squawk is a problem found with the aircraft. Anyone on the aircraft can report one.

## Report a squawk

**Report Squawk** asks for the issue, a priority, optionally the component, attachments (photos, PDFs) and notes.

Without signal (in the installed app: open it, tap the aircraft and **Report Squawk** as usual), the squawk and its photos are saved on the device and sent when the connection is back, like [flights](flights.md#with-no-signal). A signal too weak to get an answer counts as none: after 10 seconds (a minute with photos) it's saved on the device instead of waiting. Sending twice never reports it twice.

A **Ground Aircraft** squawk notifies everyone else on the aircraft who turned on notifications.

| Priority | Meaning |
|---|---|
| **Ground Aircraft** | The aircraft isn't airworthy until it's resolved. |
| **Fix Soon** | Fix before it gets worse. |
| **Fix at Next Inspection** | Can wait for the next inspection. |
| **Fix Eventually** | Minor. |

## Defer an inoperative item (91.213(d))

For inoperative equipment that isn't required, **Defer** records the decision. You confirm each condition of 14 CFR 91.213(d): not required by the type certificate, equipment list, 91.205 or another rule, nor by an AD; removed or deactivated and placarded *Inoperative*; and that a pilot or mechanic has determined it isn't a hazard. You record who decided and in which role. A deferred squawk no longer grounds the aircraft. **Undo deferral** (owners) reverses it.

## Print for a shop

**Print for shop** (above the open squawks) makes a PDF work list to hand to a shop. Tick the squawks to include (all open ones are ticked to start), add an optional note to the shop (when you need the aircraft back, how to reach you), and choose whether to include photos and space for the shop's notes.

The PDF starts with the aircraft: tail number, make and model, serial number, airframe total time, and each engine and propeller with its serial number, total time and time since overhaul. Then who prepared it (name, email, date) and your note. Each squawk follows in priority order with what was reported, the component and its serial number, who reported it and when, notes, any 91.213(d) deferral, up to four photos (other attachments are counted), and lines for the work performed, a Done box, initials and date.

Anyone on the aircraft can print it. Printing is recorded in the aircraft's history.

## Resolve a squawk

Owners and Mechanics (the **Manage squawks** permission) choose **Resolve**. You can record the fix as a logbook entry at the same time: the date, logbook, airframe total time, work performed and who signed it off. A resolved squawk can be **Reopen**ed.
