# 🧰 Tooling with mise

This project uses [mise](https://mise.jdx.dev/) to install every tool it needs and to run every
workflow as a named task. Everything lives in a single file at the repository root:
[`mise.toml`](https://github.com/soundphilosopher/basic-grpc-service-python/blob/main/mise.toml).

!!! tip "Why mise?"
    One `mise install` gives everyone the same versions of Python, uv, buf, grpcurl, mkcert and jq,
    so there is no need to install them through Homebrew, apt or Chocolatey first. The tasks act as
    living documentation: `mise tasks` shows every workflow the project supports.

## 🚀 Quick Start

[Install mise](https://mise.jdx.dev/getting-started.html), then from the project root:

```bash
mise trust          # allow this project's mise.toml (once per clone)
mise install        # install python, uv, buf, grpcurl, mkcert, jq
mise run certs:ca   # one-time: trust the mkcert root CA (may ask for sudo)
mise run setup      # uv sync --all-extras + generate TLS certs into certs/
mise run dev        # start the server on https://127.0.0.1:8443
```

Check that everything works end to end:

```bash
mise run e2e
```

## 🛠️ Tools

| Tool | Used For |
|------|----------|
| **python** | Runtime for the server and tests |
| **[uv](https://docs.astral.sh/uv/)** | Installing Python dependencies from `uv.lock` |
| **[buf](https://buf.build/)** | Linting protos, breaking-change checks, code generation |
| **[grpcurl](https://github.com/fullstorydev/grpcurl)** | Calling the server from the command line |
| **[mkcert](https://github.com/FiloSottile/mkcert)** | Locally trusted TLS certificates |
| **[jq](https://jqlang.org/)** | Building request JSON and asserting on responses in `e2e` |

## 🌱 Environment

Inside the project directory mise automatically:

- **activates `.venv`**, so `python`, `pytest`, `pyright` and `mkdocs` come from the project venv.
  This also puts the `protoc-gen-init_python` plugin on `PATH`, which `buf generate` needs.
- **sets `PYTHONPATH`** to the project root and `sdk/`, so `from basic.v1 import ...` works
  without the manual `export PYTHONPATH=...` step.
- **points uv at that venv** (`UV_PROJECT_ENVIRONMENT`) and the mise-managed Python
  (`UV_PYTHON_DOWNLOADS=never`).
- **sets `GRPC_ADDR`** (`127.0.0.1:8443`), `TLS_CERT` and `TLS_KEY`, which the tasks use.

Run `mise env` to see the exact values.

## 📋 Task Reference

Run any task with `mise run <task>`; `mise tasks` lists them all.

### Setup

| Task | What It Does |
|------|--------------|
| `setup` | `install` + `certs`: everything needed for a fresh clone |
| `install` | `uv sync --all-extras` (skipped when `pyproject.toml` and `uv.lock` are unchanged) |
| `certs` | Create `certs/local.crt` and `certs/local.key` with mkcert; skips if they exist |
| `certs:renew` | Delete and recreate the TLS certs |
| `certs:ca` | `mkcert -install`: trust the mkcert root CA in your system and browser stores |
| `clean` | Remove caches, coverage output and the built site |

### Run

| Task | What It Does |
|------|--------------|
| `dev` (aliases `run`, `serve`) | Start the gRPC server with TLS on `$GRPC_ADDR` |

### Quality & Tests

| Task | What It Does |
|------|--------------|
| `test` | Unit tests with pytest |
| `test:cov` | Unit tests with coverage (terminal summary + `htmlcov/`) |
| `e2e` | Start the server, check every RPC with grpcurl, stop the server |
| `lint` | `proto:lint` + `ruff check` |
| `typecheck` | pyright over `services/`, `utils/` and `server.py` |
| `ci` | `lint` + `test` + `e2e`: run this before opening a pull request |

### Protobuf

| Task | What It Does |
|------|--------------|
| `proto:lint` | `buf lint` with the STANDARD rules |
| `proto:format` | `buf format -w` |
| `proto:breaking` | `buf breaking` against the `main` branch |
| `proto:generate` | `buf generate` into `sdk/` (skipped when protos are unchanged) |

### grpcurl Helpers

These need a running server (`mise run dev` in another terminal).

| Task | Example | RPC Type |
|------|---------|----------|
| `grpc:list` | `mise run grpc:list` | Reflection |
| `grpc:describe [symbol]` | `mise run grpc:describe basic.service.v1.HelloRequest` | Reflection |
| `grpc:health` | `mise run grpc:health` | Health check |
| `grpc:hello [message]` | `mise run grpc:hello "World"` | Unary |
| `grpc:talk [messages...]` | `mise run grpc:talk "Hello" "I am sad" "bye"` | Bidirectional streaming |
| `grpc:background [n]` | `mise run grpc:background 5` | Server streaming |

!!! note "Verified TLS instead of `-insecure`"
    The `grpc:*` tasks and `e2e` pass `-cacert "$(mkcert -CAROOT)/rootCA.pem"` to grpcurl, so the
    server certificate is actually verified. If your certs don't match the CA, you'll get an
    error instead of a silent pass. Fix it with `mise run certs:renew`.

### Docs

| Task | What It Does |
|------|--------------|
| `docs:serve` | `mkdocs serve` with live reload |
| `docs:build` | `mkdocs build --strict` into `site/` |

## 🧪 The End-to-End Test

`mise run e2e` runs [`scripts/e2e.sh`](https://github.com/soundphilosopher/basic-grpc-service-python/blob/main/scripts/e2e.sh), which:

1. Refuses to start if something is already listening on `$GRPC_ADDR`.
2. Starts `python server.py` in the background and waits until the health check reports `SERVING`.
3. Calls every RPC through grpcurl and checks the JSON responses with jq:
    - **Reflection** lists `basic.v1.BasicService` with `Hello`, `Talk` and `Background`.
    - **Health** reports `SERVING` for `basic.v1.BasicService`.
    - **Hello** returns a CloudEvent with `specVersion` `v1.0`, the correct `source` and `type`,
      an `id` and a `time` attribute, and the greeting `Hello, e2e` inside it.
    - **Talk** returns one non-empty Eliza answer for each of 3 messages.
    - **Background** with 3 workers streams 5 events: 1 start, 3 progress updates and 1 final
      `STATE_COMPLETE` event containing 3 responses and a `completedAt` timestamp.
4. Stops the server (also on failure) and prints a pass/fail summary. If a check fails, the
   server log path is printed so you can inspect it.

## 🐛 Troubleshooting

### `mise.toml` is not trusted

Run `mise trust` once in the project directory.

### `Something is already listening on 127.0.0.1:8443`

Stop your `mise run dev` server before running `mise run e2e`.

### Certificate errors from grpcurl

Run `mise run certs:ca` (once per machine) and `mise run certs:renew`.

### `protoc-gen-init_python` not found during `buf generate`

Run `mise run install` so the plugin exists in `.venv/bin`. Then either activate mise in your
shell (`mise activate`) or use `mise run proto:generate`.
