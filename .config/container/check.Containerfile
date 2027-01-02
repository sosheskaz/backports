# Image for `mise run check:container`: build.yml's lint job (shellcheck,
# actionlint, zizmor, ruff and the script tests) on the Ubuntu release CI's
# runners use, with the tool versions pinned in .config/mise.toml.
FROM docker.io/jdxcode/mise:2026.12.19@sha256:8e23abcdcdf40603b71e82b49dd31b6f139e5a62b8fb669cfda07e4a121693f1 AS mise

FROM docker.io/library/ubuntu:resolute
# git: lint:shell lists files with it and the planner tests make scratch
# repositories. gnupg: tests/pkg-rust_test.sh signs a release manifest.
# xz-utils: the vendoring tests build .tar.xz files. No curl, so
# a test that reaches past its fake curl to the network fails.
RUN apt-get update \
	&& DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates git gnupg jq xz-utils \
	&& rm -rf /var/lib/apt/lists/*
COPY --from=mise /usr/local/bin/mise /usr/local/bin/mise
ENV MISE_TRUSTED_CONFIG_PATHS=/tools:/work \
	MISE_YES=1 \
	UV_PROJECT_ENVIRONMENT=/opt/venv
WORKDIR /tools
COPY .config/mise.toml .config/mise.toml
# The lint job's tools (its install_args), not the whole toolset.
RUN mise install aqua:koalaman/shellcheck aqua:rhysd/actionlint aqua:zizmorcore/zizmor aqua:astral-sh/uv
COPY pyproject.toml uv.lock ./
RUN mise exec aqua:astral-sh/uv -- uv sync --locked
# As in CI: a tool missing from the image is an error, not a download.
ENV MISE_AUTO_INSTALL=false
WORKDIR /work
