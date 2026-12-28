FROM judge0/judge0:1.13.1@sha256:6b5d6a66aa19a8e878a52ea3c6a560afc1086734d96e2885b561fd5c6018f082 AS runtime
USER root
ENV RAILS_ENV=production RAILS_LOG_TO_STDOUT=true BUNDLE_WITHOUT=development:test BUNDLE_FROZEN=true \
    R2P_EVALUATIONS_ONLY=true R2P_ENABLED=true RAILS_SERVER_PROCESSES=1 RAILS_MAX_THREADS=4 PORT=2358
WORKDIR /api
RUN rm -rf /api/* /api/.bundle /etc/cron.d/* /etc/sudoers.d/* && \
    printf 'root ALL=(ALL:ALL) ALL\n' > /etc/sudoers && \
    install -d -m 0700 -o judge0 -g judge0 /run/r2p /api/tmp /api/log && \
    install -d -m 0755 /api/scripts
COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 --retry 2 && bundle check
ADD --chown=0:0 application.tar /api/
RUN chmod -R u=rwX,go=rX /api/app /api/bin /api/config /api/db /api/lib /api/scripts /api/deploy && \
    chmod 0644 /api/Gemfile /api/Gemfile.lock /api/Rakefile /api/config.ru /api/LICENSE && \
    install -m 0755 /api/deploy/r2p/entrypoint /usr/local/bin/r2p-entrypoint && \
    sed -i 's/^num_boxes = .*/num_boxes = 1/' /usr/local/etc/isolate
ENTRYPOINT ["/usr/local/bin/r2p-entrypoint"]
USER judge0
FROM runtime AS worker
USER root
RUN sed -i 's/^num_boxes = .*/num_boxes = 6/' /usr/local/etc/isolate && \
    sed -i 's@^cg_root = .*@cg_root = /r2p-cgroup@' /usr/local/etc/isolate
ENV R2P_NATIVE_WORKER=1
USER judge0
CMD ["worker"]
FROM runtime AS api
USER root
RUN chmod 0755 /usr/local/bin/isolate
USER judge0
CMD ["api"]
