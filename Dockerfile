# syntax=docker/dockerfile:1

FROM ruby:2.7.5-bullseye@sha256:365df8a52b0cb34939e59c69136f7488aa8d7a8f4c2711af0a1bc25b8e8e6471

WORKDIR /opt/arachni

ENV BUNDLE_FORCE_RUBY_PLATFORM=true \
    BUNDLE_FROZEN=true \
    BUNDLE_WITHOUT=docs:prof

COPY Gemfile Gemfile.lock arachni.gemspec ./
COPY lib/version lib/version
COPY lib/arachni/version.rb lib/arachni/version.rb
RUN bundle install --jobs 4 --retry 3

COPY . .

RUN groupadd --gid 10001 arachni \
    && useradd --uid 10001 --gid 10001 --no-create-home \
        --home-dir /nonexistent --shell /usr/sbin/nologin arachni \
    && chmod 0755 script/worker

USER 10001:10001

ENTRYPOINT ["/opt/arachni/script/worker", "internal"]
CMD ["help"]
