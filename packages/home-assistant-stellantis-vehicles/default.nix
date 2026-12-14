{
  lib,
  inputs,
  buildHomeAssistantComponent,
  fetchFromGitHub,
  python3Packages,
}: let
  src = inputs.home-assistant-stellantis-vehicles;

  # The integration's own manifest carries its version, so `nix flake update` is all an update takes
  manifest = src + "/custom_components/stellantis_vehicles/manifest.json" |> builtins.readFile |> builtins.fromJSON;

  # Not in nixpkgs. The integration pins it exactly, a new release of the integration may need this bumped
  py-uconnect = python3Packages.buildPythonPackage rec {
    pname = "py-uconnect";
    version = "1.0.3";
    pyproject = true;

    # Pypi's sdist leaves out the tests' conftest and fixtures
    src = fetchFromGitHub {
      owner = "hass-uconnect";
      repo = "py-uconnect";
      tag = "v${version}";
      hash = "sha256-E1QpTFOYDXWa/UDaIyZeRtBzPy0HFHPQZgRYnqO9NdY=";
    };

    build-system = [python3Packages.setuptools];
    dependencies = [python3Packages.aiohttp];
    nativeCheckInputs = with python3Packages; [pytestCheckHook pytest-asyncio];
    pythonImportsCheck = ["py_uconnect"];

    meta = {
      description = "Async client for the FCA/Stellantis Uconnect cloud api";
      homepage = "https://github.com/hass-uconnect/py-uconnect";
      license = lib.licenses.asl20;
    };
  };
in
  buildHomeAssistantComponent {
    owner = "andreadegiovine";
    inherit (manifest) domain version;
    inherit src;

    dependencies = with python3Packages; [
      pillow
      pycryptodome
      paho-mqtt
      py-uconnect
    ];

    meta = {
      description = "Peugeot, Citroën, DS, Opel and Vauxhall cars in home assistant, through the api of their apps";
      homepage = "https://github.com/andreadegiovine/homeassistant-stellantis-vehicles";
      license = lib.licenses.mit;
    };
  }
