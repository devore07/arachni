# syntax=docker/dockerfile:1

ARG RUBY_IMAGE=ruby:3.4.10-slim-trixie@sha256:614edae6a80eb2a7cf1984f03a6d814f523a48355e8f96deb5ddd25faa86353e

FROM ${RUBY_IMAGE} AS bundle

WORKDIR /opt/arachni

ENV BUNDLE_FORCE_RUBY_PLATFORM=true \
    BUNDLE_FROZEN=true \
    BUNDLE_WITHOUT=docs:prof

RUN --mount=type=tmpfs,target=/var/cache/apt \
    apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential=12.12 \
        libssl-dev=3.5.6-1~deb13u2 \
    && rm -rf /var/lib/apt/lists/*

RUN gem install bundler --version 4.0.17 --no-document

COPY Gemfile Gemfile.lock arachni.gemspec ./
COPY lib/version lib/version
COPY lib/arachni/version.rb lib/arachni/version.rb
RUN bundle install --jobs 4 --retry 3

RUN mkdir -p /opt/supply-chain/builder-copyright \
    && dpkg-query -W -f='${binary:Package}\t${Version}\n' \
        | LC_ALL=C sort > /opt/supply-chain/builder-packages.tsv \
    && for package in $(dpkg-query -W -f='${binary:Package}\n'); do \
        copyright="$(dpkg-query -L "$package" \
            | awk '/\/copyright$/ { print; exit }')"; \
        if [ -n "$copyright" ] && [ -f "$copyright" ]; then \
            cp "$copyright" \
                "/opt/supply-chain/builder-copyright/${package}.copyright"; \
        fi; \
    done

FROM ${RUBY_IMAGE} AS runtime

WORKDIR /opt/arachni

ENV BUNDLE_FORCE_RUBY_PLATFORM=true \
    BUNDLE_FROZEN=true \
    BUNDLE_WITHOUT=docs:prof

RUN --mount=type=tmpfs,target=/var/cache/apt \
    apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates=20250419 \
        libcurl4t64=8.14.1-2+deb13u4 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=bundle /usr/local/bundle /usr/local/bundle
COPY --from=bundle /opt/supply-chain /opt/arachni/evidence/installed
COPY Gemfile Gemfile.lock arachni.gemspec ./
COPY lib/version lib/version
COPY lib/arachni/version.rb lib/arachni/version.rb

RUN mkdir -p evidence/installed/runtime-copyright \
    && dpkg-query -W -f='${binary:Package}\t${Version}\n' \
        | LC_ALL=C sort > evidence/installed/runtime-packages.tsv \
    && for package in $(dpkg-query -W -f='${binary:Package}\n'); do \
        copyright="$(dpkg-query -L "$package" \
            | awk '/\/copyright$/ { print; exit }')"; \
        if [ -n "$copyright" ] && [ -f "$copyright" ]; then \
            cp "$copyright" \
                "evidence/installed/runtime-copyright/${package}.copyright"; \
        fi; \
    done \
    && bundle exec ruby -rbundler -e \
        'Bundler.load.specs.sort_by(&:name).each { |s| puts [s.name, s.version, s.licenses.sort.join(",")].join("\t") }' \
        > evidence/installed/gem-licenses.tsv

ENTRYPOINT ["/opt/arachni/script/worker", "internal"]
CMD ["help"]

FROM runtime AS core

COPY . .

RUN groupadd --gid 10001 arachni \
    && useradd --uid 10001 --gid 10001 --no-create-home \
        --home-dir /nonexistent --shell /usr/sbin/nologin arachni \
    && chmod 0755 script/worker

USER 10001:10001

FROM runtime AS browser-base

USER root

ADD --checksum=sha256:e60f546a64ecc6b5b5ddbde7b47f1304fc8fdba9ea65fd63c16bbc994787b3d5 \
    https://storage.googleapis.com/chrome-for-testing-public/151.0.7922.47/linux64/chrome-headless-shell-linux64.zip \
    /tmp/chrome-headless-shell-linux64.zip
ADD --checksum=sha256:2faa72828261cd3c5ff00cbc71cfca57a12c26c1406e084e1a34d8d90e292140 \
    https://storage.googleapis.com/chrome-for-testing-public/151.0.7922.47/linux64/chromedriver-linux64.zip \
    /tmp/chromedriver-linux64.zip

COPY script/extract-reviewed-zip script/extract-reviewed-zip

RUN --mount=type=tmpfs,target=/var/cache/apt \
    apt-get update \
    && apt-get install -y --no-install-recommends \
        fontconfig=2.15.0-2.3 \
        fonts-liberation=1:2.1.5-3 \
        libasound2t64=1.2.14-1 \
        libatk-bridge2.0-0t64=2.56.2-1+deb13u1 \
        libatk1.0-0t64=2.56.2-1+deb13u1 \
        libatspi2.0-0t64=2.56.2-1+deb13u1 \
        libc6=2.41-12+deb13u3 \
        libdbus-1-3=1.16.2-2 \
        libexpat1=2.8.2-1~deb13u1 \
        libfontconfig1=2.15.0-2.3 \
        libfreetype6=2.13.3+dfsg-1+deb13u1 \
        libgbm1=25.0.7-2+deb13u1 \
        libglib2.0-0t64=2.84.4-3~deb13u3 \
        libnspr4=2:4.36-1 \
        libnss3=2:3.110-1+deb13u4 \
        libudev1=257.13-1~deb13u1 \
        libx11-6=2:1.8.12-1 \
        libxcb1=1.17.0-2+b1 \
        libxcomposite1=1:0.4.6-1 \
        libxdamage1=1:1.1.6-1+b2 \
        libxext6=2:1.3.4-1+b3 \
        libxfixes3=1:6.0.0-2+b4 \
        libxkbcommon0=1.7.0-2 \
        libxrandr2=2:1.5.4-1+b3 \
    && rm -rf /var/lib/apt/lists/*

RUN bundle exec ruby script/extract-reviewed-zip --self-test \
    && bundle exec ruby script/extract-reviewed-zip \
        /tmp/chrome-headless-shell-linux64.zip /opt/chrome \
    && bundle exec ruby script/extract-reviewed-zip \
        /tmp/chromedriver-linux64.zip /opt/chromedriver \
    && find /opt/chrome /opt/chromedriver -type f -exec chmod 0444 {} + \
    && chmod 0555 \
        /opt/chrome/chrome-headless-shell-linux64/chrome-headless-shell \
        /opt/chromedriver/chromedriver-linux64/chromedriver \
    && ln -s /opt/chrome/chrome-headless-shell-linux64/chrome-headless-shell \
        /usr/local/bin/chrome-headless-shell \
    && ln -s /opt/chrome/chrome-headless-shell-linux64/chrome-headless-shell \
        /usr/local/bin/google-chrome \
    && ln -s /opt/chromedriver/chromedriver-linux64/chromedriver \
        /usr/local/bin/chromedriver \
    && test "$(google-chrome --version)" = \
        'Google Chrome for Testing 151.0.7922.47' \
    && test "$(chromedriver --version | awk '{ print $2 }')" = \
        '151.0.7922.47' \
    && rm /tmp/chrome-headless-shell-linux64.zip \
        /tmp/chromedriver-linux64.zip \
    && rm -rf evidence/installed/runtime-copyright \
    && mkdir -p evidence/installed/runtime-copyright \
    && dpkg-query -W -f='${binary:Package}\t${Version}\n' \
        | LC_ALL=C sort > evidence/installed/runtime-packages.tsv \
    && for package in $(dpkg-query -W -f='${binary:Package}\n'); do \
        copyright="$(dpkg-query -L "$package" \
            | awk '/\/copyright$/ { print; exit }')"; \
        if [ -n "$copyright" ] && [ -f "$copyright" ]; then \
            cp "$copyright" \
                "evidence/installed/runtime-copyright/${package}.copyright"; \
        fi; \
    done \
    && find /opt/chrome /opt/chromedriver -type f -print0 \
        | LC_ALL=C sort -z \
        | xargs -0 sha256sum > evidence/installed/browser-files.sha256

FROM browser-base AS browser

COPY . .

RUN groupadd --gid 10001 arachni \
    && useradd --uid 10001 --gid 10001 --no-create-home \
        --home-dir /nonexistent --shell /usr/sbin/nologin arachni \
    && chmod 0755 script/worker

USER 10001:10001
