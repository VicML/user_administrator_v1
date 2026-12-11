#!/usr/bin/env sh
set -eu

repository="${LOCATION}-docker.pkg.dev/${IMAGE_PROJECT_ID}/user-admin/api"
commit_image="${repository}:git-${COMMIT_SHA}"
release_image="${repository}:${TAG_NAME}"

docker pull "$commit_image"
image_revision="$(docker image inspect --format='{{index .Config.Labels "org.opencontainers.image.revision"}}' "$commit_image")"
if [ "$image_revision" != "$COMMIT_SHA" ]; then
  echo "staging image does not identify the release commit" >&2
  exit 1
fi

image_digest="$(docker image inspect --format='{{index .RepoDigests 0}}' "$commit_image")"
case "$image_digest" in
  *@sha256:*) ;;
  *) echo "registry image digest is missing" >&2; exit 1 ;;
esac

docker tag "$commit_image" "$release_image"
docker push "$release_image" || true
docker pull "$release_image"
release_revision="$(docker image inspect --format='{{index .Config.Labels "org.opencontainers.image.revision"}}' "$release_image")"
release_digest="$(docker image inspect --format='{{index .RepoDigests 0}}' "$release_image")"
if [ "$release_revision" != "$COMMIT_SHA" ] || [ "$release_digest" != "$image_digest" ]; then
  echo "stable tag does not resolve to the tested staging image digest" >&2
  exit 1
fi

printf '%s\n' "$release_digest" > /workspace/release-image-digest
