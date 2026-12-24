# xdp-kde-nodialog overlay: patch xdg-desktop-portal-kde to skip ScreenCast/InputCapture
# permission dialogs for apps pre-authorized via D-Bus PermissionStore ("mega-authorization").
# This extends KDE's existing RemoteDesktop mega-authorization to also cover ScreenCast and InputCapture.
# Upstream: https://github.com/CreeperIsASpy/xdp-kde-nodialog
# After applying, authorize apps via:
#   dbus-send --session --type=method_call --print-reply \
#     --dest=org.freedesktop.impl.portal.PermissionStore \
#     /org/freedesktop/impl/portal/PermissionStore \
#     org.freedesktop.impl.portal.PermissionStore.SetPermission \
#     string:"kde-authorized" boolean:true string:"remote-desktop" \
#     string:"rustdesk" array:string:"yes"
# Empty app_id (host-native apps like rustdesk) is handled via wildcard:
# if ANY app is authorized, all host apps are allowed.

_final: prev: {
  kdePackages = prev.kdePackages.overrideScope (
    kfinal: kprev: {
      xdg-desktop-portal-kde = kprev.xdg-desktop-portal-kde.overrideAttrs (oldAttrs: {
        patches = (oldAttrs.patches or [ ]) ++ [
          ./patches/xdp-kde-nodialog.patch
        ];
      });
    }
  );
}
