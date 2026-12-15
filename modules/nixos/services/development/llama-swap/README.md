# Wake-on-demand inference

Ulmo serves the OpenAI-compatible API at `http://ulmo:5010/v1`, the only way in.
Manwe runs the models with its own llama-swap, which keeps one model on the gpu
at a time: a chat model in llama.cpp or the image model in stable-diffusion.cpp.
Asking for one stops the other first, they don't fit in the vram together.
Manwe's firewall lets only ulmo reach its llama-swap (`clients` of the llama-cpp
module), so no request skips waking it. The model IDs on ulmo come from manwe's
(`servedModels`). `/v1/models` lists each model's
context size as `meta.n_ctx`, the way llama.cpp does, so clients like crush know
it without waking manwe.

On the first inference request, llama-swap starts a local wake helper. If manwe's
`/health` does not answer successfully, the helper sends a Wake-on-LAN packet.
llama-swap holds the request until `/health` answers, for up to `wakeTimeout`
seconds (180 by default), then proxies it, including streaming responses.
Manwe's llama-swap loads the requested model on demand.

The helper stays alive until llama-swap stops it after one second without active
requests. This only re-arms the wake check for the next burst of requests: it
does not unload models on manwe or suspend manwe. Requests in an active
stream prevent that local idle timeout. Manwe's existing VRAM idle timeout is
unchanged. Suspending manwe while a request is in flight can still fail that
request; the proxy does not replay inference requests.

`GET /v1/models` lists the configured models without waking manwe. Ulmo's own
`/health` only checks llama-swap, not whether manwe is awake. Client timeouts
must allow for both waking manwe and loading the model.

Ulmo's endpoint has no authentication or public Caddy route. With `openFirewall`
enabled it is available to any client that can reach the listening port; keep
it on the trusted LAN/VPN. The wake packet must reach manwe's wired NIC on the
same broadcast domain.

## Checking after deployment

```sh
curl http://ulmo:5010/v1/models
curl --max-time 300 --no-buffer http://ulmo:5010/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"unsloth/Qwen3.8-27B-GGUF:IQ4_XS","messages":[{"role":"user","content":"Hello"}],"stream":true}'
```

Test the second request with manwe asleep as well as awake. Inspect
`journalctl -u llama-swap` on ulmo for wake and health-check failures.

The local integration check runs the real llama-swap against a mock backend and
replaces only the magic-packet sender. It covers discovery without waking,
warm requests, concurrent cold requests, streaming, re-arming and wake timeouts:

```sh
nix build --no-link path:.#checks.x86_64-linux.llama-swap
```

## Images

Manwe also serves an image model, Qwen-Image-2.1's turbo variant, through
stable-diffusion.cpp's `sd-server`, on ulmo as `qwen-image` at
`/v1/images/generations`. The model is left out of `/v1/models`, which chat
clients read as their list of language models; Open WebUI asks for it by id.

Manwe's llama-swap starts `sd-server` when the image model is asked for, after
stopping the chat model, and stops it again one second (`idleSeconds`) after the
last image. Open WebUI asks the chat model to answer right after every image, so
keeping it running longer would only hold on to memory: even without the model
loaded `sd-server` keeps about 2 GiB of vram, which Qwen4 needs.

`sd-server` refuses a request whose `Host` is a name it doesn't know, against
DNS rebinding, and both llama-swaps pass on the `Host` the client used. Manwe
lists ulmo's names (`ulmo`, `ulmo.arda`) in the module's `hosts`; ulmo by any
other name only works by its IP address.

The weights (13 GiB) are downloaded once at boot into
`/var/lib/stable-diffusion-cpp`, checked against their sha256. Swapping the
model deletes the previous weights.

```sh
curl --max-time 600 http://ulmo:5010/v1/images/generations \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen-image","prompt":"a lovely cat holding a sign that says hello","size":"1024x1024"}' \
  | jq -r '.data[0].b64_json' | base64 -d > cat.png
```

## Home Assistant

The pinned Home Assistant (2026.10.4) includes the native
[llama.cpp integration](https://www.home-assistant.io/integrations/llama_cpp/).
It accepts an OpenAI-compatible base URL, supports streamed conversations and
executes Home Assistant tools. No custom integration or additional AI router
is needed.

The integration is included in Home Assistant's `extraComponents`, but its
connection and Assist pipeline are not configured yet. After deploying ulmo:

1. Add the llama.cpp integration in Home Assistant, using
   `http://127.0.0.1:5010/v1` (Home Assistant and llama-swap both run on ulmo).
   No API key is required.
2. Select `unsloth/Qwen3.8-27B-GGUF:IQ4_XS:voice`, then select its conversation
   agent in an Assist pipeline. It's the conversation model on manwe: a dense
   model that fits in its vram whole, with 32k of context. The other models,
   Qwen3.6-35B-A3B for coding and Qwen4-35B-A3B on trial, don't fit in its
   vram whole. Qwen4 keeps its experts and its 10.7 GiB n-gram table in ram,
   with a 7 GiB cache of the most used experts on the gpu and 256k of
   context. It needs llama.cpp 1.1.1, which the llama-cpp module overrides to
   until nixpkgs has it.
   The `:voice` variant is the same model without thinking (a budget of 0 in
   the llama-cpp module's `thinkingBudgets`, on manwe; ulmo passes the variant
   names on as they are). With thinking the first word of a reply took about 16
   seconds, without it about 6 for a new conversation and under one for the
   next request in it.
   The `:assist` variant thinks for at most 2000 tokens, after which it is told
   to answer. Home Assistant's replies are 3000 tokens at most, so a request
   the model can't work out still gets an answer instead of running out
   mid-thought.
3. Enable the device-control tools and expose only the entities the assistant
   should control. Start with text requests and a small set of lights.

The [pinned integration's client](https://github.com/home-assistant/core/blob/2026.10.4/homeassistant/components/llama_cpp/api.py)
lists models during startup, so Home Assistant can start while manwe is asleep.
Initial configuration also sends test completions, which will wake manwe.
Those tests check API compatibility, not the reliability of actual device
control: structured tool calls, the model's chat template, Dutch responses and
cold-start latency still need testing on the real machines.

For voice, ulmo already has Wyoming and Piper configured with a Dutch voice.
No speech-to-text server is declared yet. Adding a local
[Whisper service through Wyoming](https://www.home-assistant.io/integrations/wyoming/)
would complete the speech pipeline; a microphone/speaker client can initially
be the Home Assistant companion app. Open-ended transcription is needed for
general conversation, rather than a fixed vocabulary of home-control phrases.
