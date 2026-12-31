# Description

My home server.

# Secrets

ulmo decrypts its secrets with its post-quantum age key in `/var/lib/sops-nix/key.txt`. The private key is in `secrets.yml`
(`age/key`), the public key is `age_key.pub` and its rule in `.sops.yaml`. `just machine install ulmo` puts it in
place, on a running ulmo:

```sh
just vars get ulmo age/key | jq -r . | ssh ulmo 'sudo install -d -m 700 /var/lib/sops-nix && sudo install -m 600 /dev/stdin /var/lib/sops-nix/key.txt'
```

# Host key

The private key is in `secrets.yml` (`ssh/host_ed25519_key`), the public key is `ssh_host_ed25519_key.pub`, which every
machine trusts as ulmo.
