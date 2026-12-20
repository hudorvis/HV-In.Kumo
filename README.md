# In.Kumo v26.12.20.05

Native SwiftUI control panel for iPhone and iPad running iOS 17 or later. The bundle identifier is `au.h-v.in.kumo`. The marketing version is 1.0.

## Channel settings and locks

Press and hold any source or destination for 0.6 seconds to edit its **Name** (KUMO line 1) and **Description** (line 2). The patch panel displays the combined label and keeps the routing information underneath. **Save** writes only changed fields. **Cancel** discards edits. Opening the editor cancels any pending Take. In Demo, editing affects the simulated router only.

Destinations also have a **Lock** switch. Turning it off requires confirmation when you save. A locked output cannot be changed by Take or by any salvo that would reroute it. Source labels have no hardware lock. Edits use independent requests. In.Kumo compares the labels before saving and reads back each change. It checks the feed and lock again before writing a lock change. If a step fails, earlier changes may already be on the router. Reload the channel before trying again.

For your first live check, use a spare off-air destination. Record its current settings, change one label, verify it in the KUMO web panel and restore it. Toggle Lock, check both panels and verify that routing is unchanged. Restore the prior lock state.

The settings and Salvos sheets use the same scalable 13 pt body, 11 pt secondary and 15 pt title styles at default size. The Salvos icon stays at the upper left in full screen.

## Try the panel

The app starts in **Demo**. Choose **FlyCam** on the left and **Preview** on the right, or select them in reverse order. With a destination selected, the only highlighted source is its live feed. Check the pending change beside Take. Selecting a new source after the destination also draws a dashed preview. Moving to a different destination cancels the previous proposal. Tap **Take** to switch the simulated output. Tap **×** to cancel a pending change. **Program** is locked in the demo.

Solid cables show the currently reported routes. Each source shows the destination names it feeds. On a small screen, “Program +2” means Program and two more outputs. Select the source and tap the list button beside Take to see every output number and name. Each destination shows its current source. An empty circle identifies an unused source. When you select a source, its cables stand out. Scroll both lists together to keep the lines aligned. A selection stays active while you scroll.

Tap either the status at the left or the router name at the right to open **Kumo Routers**. The upper-right arrows expand the view. The connection row remains accessible in full screen.

- **Nearby** shows **Looking for Kumo** during discovery. Tap a router to connect. A checkmark marks the active router.
- **Add Manual** accepts an IPv4 address or a .local hostname. Enter an optional name. Choose **Save** to keep the address even when offline, or **Connect** to open it now. Use the information button to edit the entry or enter a password.
- **Recent** keeps the last five distinct addresses with a successful connection. Reconnecting moves that address to the front. Failed attempts and demo use do not displace entries.
- **Saved** holds your starred routers. Tap the star again to remove a saved entry. Recent history is independent.
- **Keep Screen Awake** defaults to on and remembers your preference across launches. The app releases the idle timer when it stops being active. **Colour by Source** switches between dark and tinted rows.

Green indicates an available router, red indicates that the router could not be verified, and a spinner means a check is pending. Known or KUMO-named devices requesting authentication can appear with a lock. The picker checks known addresses about every eight seconds while open. It uses Bonjour HTTP announcements on port 80 and reads KUMO product and port counts without writing any routes. Networks that block multicast, renamed password-protected devices and firmware that does not advertise the HTTP service may require manual entry. An IP address and a hostname for the same device are treated as different entries.

Open `In.Kumo-Demo.html` in a JavaScript-enabled browser to try an offline approximation of the interface. The demo simulates network status with sample routers. Real discovery, route changes and persistent router lists are in the iOS app. Browser support for screen wake varies. The iOS application uses native views and does not embed the HTML file.

## Salvos

Tap **Salvos** at the upper left or the stack icon in full screen. Select one of the connected KUMO’s eight slots. The count beside a saved name shows how many assigned outputs differ from the current routing. Refresh the list to see changes made on another panel. The offline demo has three example presets and five empty slots. Try **Rehearsal** to preview three changes. Demo edits are temporary.

- **Save current routes** takes a snapshot of all current outputs, including locked outputs. Choose an empty slot and enter a unique name. Confirming an overwrite replaces the entire selected preset, including any partial routing. A pending single-output Take is excluded.
- **Recall** shows each affected destination with its current and proposed source. Check the router and confirm to switch. In.Kumo blocks the whole recall if a change would affect a locked destination. If all assigned routes match, Recall is disabled. For partial salvos, unassigned outputs are expected to stay unchanged.
- **Rename** changes the label while keeping all existing assignments, including unassigned entries.
- **Delete** clears the slot after confirmation. The slot becomes available for reuse. Save, Rename and Delete do not issue a switch command.

The client uses the [AJA KUMO REST Automation examples](https://www.aja.com/support/item-download/9616/kumo_automation_4.7.1.zip) as its reference for the 64-entry salvo format and the /options form. It checks the selected slot before writing and compares the result with the requested data. For Save and Recall it also checks the routes and locks against the reviewed state. Recall sends a single TakeSalvo request and verifies all output sources afterwards. These checks are separate network calls. Another controller could still change a slot or route in between them. If a result is unconfirmed, inspect the device before retrying. There is no automatic rollback.

### Off-air salvo test

1. Use a dedicated test router with no programme feeds on air. Back up its configuration, note the current routes and check for an empty slot in the AJA web panel.
2. Save the current routes in that empty slot. Confirm the name and routes on the web panel, then rename it and check that the routes are intact.
3. Change one unused output. Reopen the saved preset and check that the preview lists only that destination. Lock that output from the web panel and wait for the app to show the lock. Verify Recall is disabled.
4. Unlock the test output. Confirm Recall once and verify the original routing on the monitor and web panel. Delete only the test salvo and verify the slot is empty and all routes remain unchanged.

## Connect and test on an isolated output

1. Use a KUMO configured for single-link routing on a trusted control LAN. Connect the iPhone or iPad to that LAN over Wi-Fi or Ethernet.
2. Tap **Demo** or the router name, allow Local Network access and select a nearby router. Alternatively choose **Add Manual**, enter the address without a URL prefix and supply the password if required. Tap **Connect**.
3. Wait for **Connected**. Compare the labels, port count, routes and locks against the AJA web panel before using Take. The app reads both label lines. Choose **Reload labels and routes** after changing labels.
4. Use an unlocked, unused test destination with a monitor attached. Note its current source. Select a test feed and the destination. Check the proposed route and tap **Take**. Confirm the signal on the monitor and compare the app with the web panel.
5. Restore the original route. Verify external changes and destination locks using the web panel. Test loss of connectivity and foreground resync before relying on the panel during a show.

The client uses plain HTTP on port 80 with an ephemeral session. The app saves the address and display preferences locally. Credentials are submitted only for login and are not stored by the app. Avoid untrusted networks.

## Protocol and limits

The client reads KumoProductID, NumberOfSources and NumberOfDestinations and checks the combination before enabling control. The implementation targets 1604, 1616, 3204, 3232 and 6464 layouts plus the listed 16, 32 and 64 square 12G identifiers. This is a target list, pending hardware verification. Dual/quad-link and grouped switching are outside this revision. The app does not detect ganged operation. Confirm single-link operation on the hardware first.

The app reads the status and lock of one destination at a time, with a 55 ms pause per destination plus network latency. Larger frames can take several seconds to refresh. The display shows routing data, not a signal probe. The client checks source and lock again immediately before writing, then reads the destination back. Another controller can still change the output between requests. If the request fails, confirm actual routing on the device before reconnecting. The app does not intentionally retry a Take.

Reference material for the implementation includes the [AJA KUMO manual](https://www.aja.com/assets/support/files/9966/en/AJA_KUMO_Series_Manual_v4.9.pdf) and the [Bitfocus KUMO module](https://github.com/bitfocus/companion-module-aja-kumo) for HTTP parameter names and login conventions.

## Build and validation

Open `InKumo.xcodeproj`, select the shared **InKumo** scheme and choose a simulator. For a physical device, configure the signing team and register the bundle identifier.

Run `bash Tests/check.sh` on a Mac with Xcode selected to test the Swift client against an in-memory URLProtocol stub. It covers recent and saved addresses, destination lists, product identification, matrix loading, label parsing, 1-based addressing, locks, changed outputs, successful writes and mismatched readback. Salvo checks cover all four operations, stale presets, partial assignments, locked outputs and failed verification. Run `node Tests/demo.cjs` for the preview logic. This latter test uses a document stub and does not check rendering.

The GitHub Actions workflow runs both checks and builds for the iOS simulator. Codemagic uses the **In.Kumo** workflow, the **In.Sync** Apple integration and an App Store distribution profile for the new identifier. It produces a signed IPA when provisioned. The workflow uploads the IPA to App Store Connect for internal TestFlight testing. It does not submit a build for external beta review or public release. No third-party packages, subscription, trial or purchasing flow are included.

### First TestFlight build

1. Register the explicit iOS App ID `au.h-v.in.kumo` in Apple Developer. Create the corresponding iOS record in App Store Connect using In.Kumo, version 1.0 and a unique SKU such as `HV-IN-KUMO-001`.
2. Create an App Store Connect provisioning profile for this App ID with the current Apple Distribution certificate that matches the signing identity in the Codemagic team. Upload the profile in the team's code signing identities or fetch it from Apple. Check for a matching certificate.
3. Add this GitHub repository to that team in Codemagic. The Apple integration must be named `In.Sync` and have access to In.Kumo. Start the **In.Kumo** workflow on `main`. It uses the latest stable Xcode image and assigns the source build number plus the Codemagic workflow build number.
4. Once Apple processes the upload, resolve any export compliance prompt. In TestFlight create an internal group, invite yourself and add the build. Enable automatic distribution for subsequent builds if desired. The two submission flags in the workflow deliberately leave review and distribution to App Store Connect.
5. Accept the invitation in TestFlight. Start with Demo, then allow Local Network access and use the off-air checks above.

The offline demo and simulated router tests cannot verify a physical KUMO or local network access on iOS.
