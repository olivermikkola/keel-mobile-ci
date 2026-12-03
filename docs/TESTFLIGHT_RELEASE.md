# Keel TestFlight release

Use the existing [App Store Connect record](https://appstoreconnect.apple.com/apps/6833182988/testflight/ios)
for `com.olivermikkola.keelmobile`. The working TestFlight name is
**Keel - Local AI**, pending availability in App Store Connect. The public
invitation can be checked at [TestFlight](https://testflight.apple.com/join/EUndG8rD).
The site's landing page and privacy policy are on [MoE Systems](https://moesystems.com/keel-mobile/).

## 1. Prepare one candidate

- Record the private `main` commit, the full CI mirror run, the Xcode Cloud
  archive link, and the processed TestFlight build number. Check each link
  against that commit. Run the starter-writing and work-model SQL checks on
  that source. Review build warnings and any skipped core tests.
- Use the existing Xcode Cloud workflow on the private repository. In App Store
  Connect, confirm processing and export compliance passed for the exact build.
  Use an external-eligible build for external testing.
- Keep the main app ID `com.olivermikkola.keelmobile`, share extension
  `com.olivermikkola.keelmobile.share`, and widget
  `com.olivermikkola.keelmobile.widget`. The app and share extension use
  `group.com.olivermikkola.keelmobile`; the widget uses no App Group.
- Confirm the beta description, feedback address and reviewer contact in
  App Store Connect. Use the live [privacy policy](https://moesystems.com/keel-mobile/privacy/).
  Base privacy answers on verified app, SDK and optional service data flows.

## 2. Verify the signed app before adding it to the external group

Use an existing internal install for the upgrade check and a spare device or
test account for a clean install. Capture device, OS, build, model, input,
observed result and any screenshot or redacted trace. Test at least the oldest
performance tier advertised in the beta and one current iPhone; cover iPad
while the beta is offered on iPad.

| Test | Pass criteria |
|---|---|
| First run | A first-time tester completes model setup without coaching. On a device eligible for Apple on-device, check both with and without that model available. Elsewhere, verify the recommended model and its size, cancel or interrupt the transfer, and resume it. |
| Real starter reply | After setup, go offline, open a fresh chat, and select Chat in the header. Ask for a friendly one-sentence rewrite of “I will be 17 minutes late.” The result changes the tone and keeps the number 17. Record time to first visible text and completion. |
| File work | Save the example below as `sales.csv` in Files, share it into Keel, and open Work with a tool-capable model that fits the device. Ask for the sum by category and an exportable CSV. Confirm the result comes from a tool, the two totals are exact, and the original file is intact. Open the export in Files or Numbers, then reopen the task after relaunch. |
| Recovery | Stop an active reply and return after locking or switching apps. Check that the selected model, saved work and any partial result remain usable. Confirm pending changes and external actions require the intended decisions. |
| System integration | Open Send to Keel from Files and Photos. Check a denied permission, cancellation, and a repeated open. If the widget is offered, open a fresh chat from it after an update. |
| Upgrade | Update an existing TestFlight installation. Check saved chats, installed models, imported files, and share-sheet handoff. |
| Optional services | For each service offered in the candidate, verify a real independent sign-in or connection, scoped access, cancellation, and disconnect. Include the supported path in review notes. |

Sample CSV

```csv
category,amount
Travel,12
Food,7
Travel,5
Food,8
```

Expected totals are **Food 15**, **Travel 17**. Row order is immaterial.

GitHub is optional for the standalone beta. The broker currently returns the
`keel-mobile-oliver` installation URL. Before inviting testers to use the
GitHub App flow, verify installation on a disposable repository with a separate
GitHub account, then verify the approved branch and PR workflow. Keep the
external group assignment pending if the candidate exposes a broken onboarding
path.

## 3. App Store Connect copy

### Beta app description

> Keel runs AI models on your iPhone or iPad. Write and revise text, ask questions
> about files you share into a chat, and use Work mode for tasks such as summarizing
> a spreadsheet and exporting a result. Download a compatible model first, then
> use it offline. Keel needs no account or computer for local tasks. Optional
> online connections are available separately.

### What to Test

> Set up a recommended model and try a short writing task. Then share a small,
> non-sensitive CSV from Files, open Work, and ask Keel to calculate a total.
> Compare the result with your source file and try exporting it. Try stopping a
> reply or leaving and reopening the app. If something fails, send TestFlight
> feedback with your device, model name, and the step where you got stuck.

### Beta review notes

> Keel runs its primary chat and file workflows directly on the device. There
> is no Keel sign-in. On a device with Apple's on-device model available, send
> a short writing prompt. Otherwise, select the recommended download and wait
> for it to finish. Try a calculation on the welcome screen for an immediate
> example before model setup.
>
> To try file tools, select a compatible downloaded model, share a small CSV
> from Files to Keel, switch the chat header to Work, and ask for the amount
> column total. The model runs inside the app. The JS and SQL tools are scoped
> to the task. The phone can complete local tasks offline after model setup.
> About shows the build number, privacy information and model notices.

Add the exact tested device, model name, verified setup time, optional service
instructions and any necessary review resources for the selected build.

## 4. External TestFlight handoff

- Verify the existing external group's build assignments, invitation settings
  and notifications in App Store Connect. For a build that needs Beta App Review,
  submit with final test information and wait for Apple's decision.
- Check the invitation with an independent tester on a compatible device.
  Verify acceptance, install and the build number shown on the phone. A public
  page loading establishes reachability. Apple processing, reviewer approval and
  tester install are separate evidence.
- Keep the decision to notify testers or widen the public link separate from
  preparing the candidate. Keep the release decision and known issues with the
  evidence from this run.

[Apple's external TestFlight instructions](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/) ·
[Apple's TestFlight metadata instructions](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/)
