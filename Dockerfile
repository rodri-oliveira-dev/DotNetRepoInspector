# syntax=docker/dockerfile:1

# Use the patched .NET 8 SDK from Debian 12 and the patched .NET 10 SDK
# from Ubuntu 24.04 Noble for linux/amd64 and linux/arm64. Both supply
# compatible .NET installation trees; pin multi-platform manifests by digest.
# The .NET 10 SDK digest below is the 10.0.405 (10.0.16 runtime) Noble image.
FROM mcr.microsoft.com/dotnet/sdk:8.0.428-bookworm-slim@sha256:1b955f179b02df4f0eb5fadedaa898cbe44d620a64aab52eec72c8e91d1355b5 AS dotnet8

# This stage follows TARGETPLATFORM and provides the architecture-correct .NET 10
# muxer/runtime/SDK files copied into the final multi-architecture image.
FROM mcr.microsoft.com/dotnet/sdk:10.0-noble@sha256:aff8e56307cc2389d1b07d60a2d9512402361d445be6e24630e1edf89ae50bcd AS dotnet10

# The application itself is framework-dependent/architecture-neutral, so compile
# on BUILDPLATFORM to avoid emulating the SDK during the publish stage.
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:10.0-noble@sha256:aff8e56307cc2389d1b07d60a2d9512402361d445be6e24630e1edf89ae50bcd AS build

ARG PRODUCT_VERSION=0.0.0
ARG REPOSITORY_COMMIT=local

WORKDIR /src
COPY . .

RUN dotnet restore ./src/DotNetRepoInspector.Cli/DotNetRepoInspector.Cli.csproj \
    && dotnet publish ./src/DotNetRepoInspector.Cli/DotNetRepoInspector.Cli.csproj \
        --configuration Release \
        --no-restore \
        --output /out \
        /p:UseAppHost=false \
        /p:Version="${PRODUCT_VERSION}" \
        /p:RepositoryCommit="${REPOSITORY_COMMIT}"

# Use the minimal Microsoft runtime-deps image for the operating-system layer,
# then copy only the .NET installation required for SDK selection and MSBuild
# inspection. Noble avoids the Azure Linux package findings seen in the previous
# composition while preserving Microsoft's supported container baseline.
FROM mcr.microsoft.com/dotnet/runtime-deps:10.0.16-noble@sha256:b1a0b1e8116082810ca5962a25a5fbbbc5c1254562305454f6747122dbf25545 AS final

# Refresh patched Ubuntu packages for CVE-2026-109518 and CVE-2026-136270.
# Keep package versions pinned to make the security remediation auditable.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
        apt=2.8.4ubuntu0.1 \
        libc-bin=2.39-0ubuntu8.13 \
        libc6=2.39-0ubuntu8.13 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=dotnet10 /usr/share/dotnet/ /usr/share/dotnet/

# Preserve the repository's supported SDK matrix inside one image. The .NET 10
# SDK remains authoritative for the dotnet muxer; the serviced .NET 8 SDK is
# overlaid side-by-side and satisfies the repository's 8.0.100 + latestFeature
# fixture. Workloads themselves are outside the supported container contract, so
# only the documented first-run workload integrity check is skipped.
COPY --from=dotnet8 /usr/share/dotnet/host/ /usr/share/dotnet/host/
COPY --from=dotnet8 /usr/share/dotnet/packs/ /usr/share/dotnet/packs/
COPY --from=dotnet8 /usr/share/dotnet/sdk/ /usr/share/dotnet/sdk/
COPY --from=dotnet8 /usr/share/dotnet/sdk-manifests/ /usr/share/dotnet/sdk-manifests/
COPY --from=dotnet8 /usr/share/dotnet/shared/ /usr/share/dotnet/shared/

COPY --from=build /out/ /opt/dotnet-repo-inspector/

ENV DOTNET_CLI_HOME=/tmp/dotnet-home \
    DOTNET_NOLOGO=true \
    DOTNET_SKIP_FIRST_TIME_EXPERIENCE=true \
    DOTNET_CLI_TELEMETRY_OPTOUT=true \
    DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE=true \
    DOTNET_SKIP_WORKLOAD_INTEGRITY_CHECK=true \
    NUGET_PACKAGES=/tmp/nuget/packages \
    NUGET_XMLDOC_MODE=skip \
    HOME=/tmp \
    XDG_RUNTIME_DIR=/tmp \
    XDG_CACHE_HOME=/tmp/.cache

# runtime-deps intentionally has no dotnet executable. Expose the copied muxer,
# remove optional SDK tooling outside the Inspector contract (.NET 8 formatting
# and .NET 10 JWT development tooling affected by CVE-2026-128145), and prepare
# the documented source/output mount points for the non-root app user.
RUN ln --symbolic /usr/share/dotnet/dotnet /usr/bin/dotnet \
    && rm -rf /usr/share/dotnet/sdk/8.0.*/DotnetTools/dotnet-format \
        /usr/share/dotnet/sdk/10.0.*/DotnetTools/dotnet-user-jwts \
    && mkdir --parents /repo /artifacts \
    && chown "$APP_UID:$APP_UID" /repo /artifacts

LABEL org.opencontainers.image.title="DotNetRepoInspector" \
      org.opencontainers.image.description="Deterministic inspection and classification of .NET repositories using evaluated MSBuild metadata." \
      org.opencontainers.image.source="https://github.com/rodri-oliveira-dev/DotNetRepoInspector" \
      org.opencontainers.image.documentation="https://github.com/rodri-oliveira-dev/DotNetRepoInspector/blob/main/docs/en/container.md" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.authors="Rodrigo de Oliveira"

WORKDIR /repo
USER $APP_UID

ENTRYPOINT ["dotnet", "/opt/dotnet-repo-inspector/DotNetRepoInspector.Cli.dll"]
