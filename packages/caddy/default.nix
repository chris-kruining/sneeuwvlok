{caddy}:
# The hash is of the go modules of the plugins, it changes with every caddy or go in nixpkgs, `./fix-hash.sh` updates it
caddy.withPlugins {
  plugins = ["github.com/corazawaf/coraza-caddy/v2@v2.1.0"];
  hash = "sha256-9Q+MUEWcryl/ghjgvYYoa7N1nhs2nZJ3g5AbUGiZaLk=";
}
