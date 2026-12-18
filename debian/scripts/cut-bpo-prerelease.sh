#!/bin/sh
# Salsa workflow script for cutting backports pre-releases for the PPA
#
# We use this to produce (and later test) packages before an upload to the
# official backports.
#
# We can reasonably only automate by assuming that the previous entry is also
# just a standard backport, that is: just a bunch of changes, and a d/changelog
# entry on top of that, and we are just re-basing unto debian/unstable.
set -eu

usage() {
	echo "Usage: ${0} [--release-branch RELEASE_BRANCH] PRERELEASE_BRANCH"
}

RELEASE_BRANCH=debian/unstable
while [ $# -gt 0 ]; do
	case "$1" in
	--release-branch)
		if [ $# -lt 2 ]; then
			echo "option $1 requires an argument" >&2
			exit 1
		fi
		RELEASE_BRANCH="$2"
		shift 2
		;;
	--release-branch=*)
		RELEASE_BRANCH="${1#*=}"
		shift
		;;
	-h|--help)
		usage
		exit 0
		;;
	--)
		shift
		break
		;;
	-?*)
		echo "unknown option: $1" >&2
		exit 1
		;;
	*)
		break
		;;
	esac
done

if [ $# -gt 1 ]; then
	echo  "expected exactly one PRERELEASE_BRANCH argument" >&1
	exit 1
fi
PRERELEASE_BRANCH="$1"

PRERELEASE_PREFIX="${PRERELEASE_BRANCH%/*}"
RELEASE_PREFIX="${RELEASE_BRANCH%/*}"

DISTRIBUTION="${PRERELEASE_BRANCH#*/}"
case "$DISTRIBUTION" in
trixie-backports)
	VERSION_SUFFIX='~bpo13+1~pre1'
	;;
resolute-backports)
	VERSION_SUFFIX='~bpo26.04.1~pre1'
	;;
noble-backports)
	VERSION_SUFFIX='~bpo24.04.1~pre1'
	;;
*)
	echo "Unsupported distribution: $DISTRIBUTION" >&2
	exit 1
esac

git checkout "$RELEASE_BRANCH"
RELEASE_VERSION="$(dpkg-parsechangelog -S Version)"
RELEASE_TAG="$(echo "${RELEASE_PREFIX}/${RELEASE_VERSION}" | tr ':~' '%_')"
PRERELEASE_VERSION="${RELEASE_VERSION}${VERSION_SUFFIX}"
PRERELEASE_TAG="$(echo "${PRERELEASE_PREFIX}/${PRERELEASE_VERSION}" | tr ':~' '%_')"

echo PRERELEASE_BRANCH="$PRERELEASE_BRANCH"
echo PRERELEASE_PREFIX="$PRERELEASE_PREFIX"
echo PRERELEASE_VERSION="$PRERELEASE_VERSION"
echo PRERELEASE_TAG="$PRERELEASE_TAG"
echo RELEASE_BRANCH="$RELEASE_BRANCH"
echo RELEASE_PREFIX="$RELEASE_PREFIX"
echo RELEASE_VERSION="$RELEASE_VERSION"
echo RELEASE_TAG="$RELEASE_TAG"

# This should also handle the case where debian/unstable has been updated but
# it's d/changelog hasn't
if git show-ref --verify --quiet "refs/tags/$PRERELEASE_TAG"; then
	echo "Pre-release tag $PRERELEASE_TAG already exists; skipping"
	exit 0
fi

# See header. We assume we are just rebasing an existing branch
git branch -a
CHANGED_FILES="$(git diff --name-only "$RELEASE_BRANCH~1" "$RELEASE_BRANCH")"
echo CHANGED_FILES="$CHANGED_FILES"
if [ "$CHANGED_FILES" != "debian/changelog" ]; then
	echo "Last change on $RELEASE_BRANCH must be to debian/changelog alone."
	exit 0
fi

git checkout "$PRERELEASE_BRANCH"
# Drop the commit with the aforementioned d/changelog amendment
git reset --hard HEAD~1
# Try to rebase the patches
git rebase "$RELEASE_BRANCH"
# Generate the new backports entry
# --dch-opt='-b' is needed because we are creating an "older" tag
gbp dch \
	--ignore-branch \
	--git-author \
	--no-full \
	--distribution="$DISTRIBUTION" \
	--debian-tag='llama.cpp-dev/%(version)s' \
	--new-version="$PRERELEASE_VERSION" \
	--dch-opt='-b'
# Indicate that we are a rebuild for our PPA
HINT="Rebuild for $DISTRIBUTION, for pre-release on apt.ai.debian.net."
if grep --quiet '\* UNRELEASED' debian/changelog 2>/dev/null; then
	# If no patches exist to rebase, gbp dch generates a placeholder entry
    sed -i "s/^  \* UNRELEASED\$/  * $HINT/" debian/changelog
else
	sed -i "0,/^$/ s/^$/\n  * $HINT/" debian/changelog
fi

echo "Generated the following changelog entry"
echo "======================================="
git diff
echo "======================================="

if [ -n "$SALSA_WORKDIR" ] && git show-ref --verify --quiet "refs/tags/$RELEASE_TAG"; then
	echo "Main release has been tagged, so prerelease can be tagged, too"
	mkdir -p "$SALSA_WORKDIR/$PRERELEASE_BRANCH"
	touch "$SALSA_WORKDIR/$PRERELEASE_BRANCH/publish"
    echo "$PRERELEASE_TAG" > "$SALSA_WORKDIR/$PRERELEASE_BRANCH/tag"
    echo "Prepare changelog for apt.ai.debian.net release $PRERELEASE_VERSION" > \
		"$SALSA_WORKDIR/$PRERELEASE_BRANCH/msg"
fi
