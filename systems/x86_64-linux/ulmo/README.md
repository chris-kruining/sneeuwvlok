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

The private keys are in `secrets.yml` (`ssh/host_ed25519_key`, `ssh/host_mldsa44_ed25519_key`), the public keys are
`ssh_host_ed25519_key.pub` and `ssh_host_mldsa44_ed25519_key.pub`, which every machine trusts as ulmo. The machines of
this flake prefer the post-quantum one. On a machine that doesn't get its known hosts from this flake (windows, wsl, the
phone), trust the new keys after a change. They have to match the files:

```sh
ssh-keygen -R ulmo && ssh-keygen -R git.amarth.cloud
ssh-keyscan -t ed25519,mldsa44-ed25519 ulmo git.amarth.cloud
```
