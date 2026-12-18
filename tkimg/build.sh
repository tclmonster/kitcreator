#! /usr/bin/env bash

# BuildCompatible: KitCreator

version='2.1.2'
url="https://sourceforge.net/projects/tkimg/files/tkimg/2.1/tkimg%20${version}/Img-${version}.tar.gz"
sha256='932d386142e5aaff74add63da283d0547f0515d6155b9a2b69b433f9c353271a'
pkg_no_support_for_static='1'

configure_extra=(--with-tk=${KITCREATOR_DIR}/tk/inst/lib)

# Drop unselected formats from what "package require Img" loads
function filter_img_requires() {
	local formats="$1" index="$2"

	awk -v formats="${formats}" '
		BEGIN {
			split(formats, names)
			for (i in names) {
				wanted["img::" names[i]] = 1
			}
		}

		{ sub(/\r$/, "") }  # Upstream file uses CRLF

		$1 == "package" && $2 == "require" && $3 ~ /^img::/ {
			if (!($3 in wanted)) {
				next
			}
		}

		{ print }
	' "${index}"
}

# KC_TKIMG_PKGS selects image formats; the libraries they need are added here
function preconfigure() {
	local format formats zlib libpng libtiff libjpeg
	local index='base/pkgIndex.tcl.in'

	KC_TKIMG_PKGS="${KC_TKIMG_PKGS:-all}"
	if [ "${KC_TKIMG_PKGS}" = "all" ]; then
		return 0
	fi

	for format in ${KC_TKIMG_PKGS}; do
		case "${format}" in
			bmp|dted|flir|gif|ico|pcx|pixmap|ppm|ps|raw|sgi|sun|tga|window|xbm|xpm)
				;;
			jpeg)
				libjpeg='libjpeg'
				;;
			png)
				zlib='zlib' libpng='libpng'
				;;
			tiff)
				zlib='zlib' libtiff='libtiff' libjpeg='libjpeg'
				;;
			*)
				echo "Error: unknown tkimg format '${format}'" >&2
				return 1
				;;
		esac

		formats="${formats} ${format}"
	done

	make_extra=("SUBDIRS=${zlib} ${libpng} ${libtiff} ${libjpeg} base ${formats}")

	filter_img_requires "${formats}" "${index}" > "${index}.new" || return 1
	mv "${index}.new" "${index}" || return 1
}

function install() {
	${MAKE:-make} tcllibdir="${installdir}/lib" "${make_extra[@]}" install-libraries
}
