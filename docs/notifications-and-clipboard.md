# Notifications and clipboard

In Apfelbindung, open **Settings → Plugins** and select the paired device. Preferences are stored per device.

## Notifications

- In **Notifications → Notification apps…** you can choose which phone apps appear on this Mac. The list fills in as notifications arrive. Disabling an app also hides the notifications it already showed on the Mac, without deleting them on the phone.
- To stop an app from sending its notifications, choose the allowed apps in the notification add-on settings of **KDE Connect on Android**. The Mac filter only controls what Apfelbindung displays after receiving it; it does not control alerts from the separate calls add-on.
- If Android includes actions in a notification, you can run them from **Phone actions** in the Apfelbindung list.
- macOS does not provide a public API to forward notifications from other Mac apps to Android. Apfelbindung does not support that direction.

## Text clipboard

In **Clipboard Sync** you can enable **Send Mac clipboard automatically** and **Receive phone clipboard** separately. **Send clipboard now** sends the current Mac text once, even when automatic sending is off.

Since Android 10, Android normally prevents KDE Connect from reading the clipboard in the background. Apfelbindung can apply received text automatically, but it cannot make the phone send it. If copying in another app does not send the text, open KDE Connect on the phone, select the Mac, and use **Send clipboard**.

## Verification on macOS and Android

| Test | Expected result |
| --- | --- |
| Send two notifications from the same app with different images, or update a notification without changing its text. | Each one shows its image; an update that carries no image or hash does not keep the previous one. |
| Update or cancel a notification while its image is downloading. | The earlier download does not replace the update or restore the canceled notification. |
| Block an app, send another notification from that app, and restart Apfelbindung. | It does not appear on the Mac and the filter is kept; other apps and devices are unchanged. |
| Run an Android action from **Phone actions** or reply from a compatible macOS alert. | KDE Connect executes the action or delivers the reply for that notification. |
| Send `A` from Android, copy `B` on the Mac, and send `A` from Android again. | The Mac pastes `A` again; receiving text does not forward it to Android or another connected device. |
| Disable **Receive phone clipboard** and send other text from Android. | The Mac clipboard does not change. |
| Copy new text on the Mac while the phone is disconnected and then reconnect it. | A connection sync with an earlier timestamp does not replace that text. |
