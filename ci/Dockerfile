# CI tooling only; image release selection belongs to run-in-container.sh.
FROM alpine:3.25
RUN apk add --no-cache bash dtc fakeroot git mkinitfs mtools python3 squashfs-tools u-boot-tools
USER nobody
WORKDIR /tmp
ENV HOME=/tmp
CMD ["sh", "-ec", "tar xf -; exec sh ci/offline.sh"]
