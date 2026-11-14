#! /usr/bin/env bash

# BuildCompatible: KitCreator

version='1.0'
url="https://github.com/bandoti/tkcapture/archive/refs/tags/v${version}.tar.gz"
sha256='1e88067c98fc2483e308649512a85580c9a91cf17d4157b8c4dd0cc9c77f6f0c'

configure_extra=(--with-tk=${KITCREATOR_DIR}/tk/inst/lib)

function predownload() {
	case "${TCL_VERSION}" in
		8.*)
			echo "tkcapture requires Tcl/Tk 9.0 or later (found ${TCL_VERSION})" >&2
			return 1
			;;
	esac
}

function postinstall() {
	if [ "${pkg_configure_shared_build}" = '0' ]; then
		(
			eval "$(grep '^PKG_LIBS=' config.log)" || exit 1

			find "${installdir}" -type f -name '*.a' | while IFS='' read -r filename; do
				echo "${PKG_LIBS}" > "${filename}.linkadd"
			done
		) || return 1
	fi
}
