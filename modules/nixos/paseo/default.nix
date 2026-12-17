# Access password for the Paseo daemon.
#
# Once the daemon leaves loopback (listening on 0.0.0.0) it must be
# authenticated, otherwise any device able to reach the port could control
# the agents running on this machine. The password is decrypted by sops at
# runtime and rendered into a systemd EnvironmentFile (a single
# PASEO_PASSWORD=... line) read by the maiko user service.
# To rotate the password: sops secrets/paseo.yaml
{
  config,
  ...
}:

{
  sops.secrets.paseoPassword = {
    sopsFile = ../../../secrets/paseo.yaml;
    key = "password";
  };

  # The rendered file is read by the maiko user service (systemd --user), so
  # it must be owned by maiko; the raw secret above keeps the default root
  # owner.
  sops.templates."paseo-password.env" = {
    content = "PASEO_PASSWORD=${config.sops.placeholder.paseoPassword}";
    owner = "maiko";
  };
}
