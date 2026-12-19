# CI tooling only; image release selection belongs to run-in-container.sh.
FROM alpine:3.25
RUN apk add --no-cache dtc git mkinitfs python3 u-boot-tools
WORKDIR /tmp
ENV HOME=/tmp
CMD ["sh", "-ec", "tar xf -; exec sh ci/offline.sh"]
