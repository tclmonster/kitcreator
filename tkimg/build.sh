#! /usr/bin/env bash

# BuildCompatible: KitCreator

version='2.1.2'
url="https://sourceforge.net/projects/tkimg/files/tkimg/2.1/tkimg%20${version}/Img-${version}.tar.gz"
sha256='932d386142e5aaff74add63da283d0547f0515d6155b9a2b69b433f9c353271a'
pkg_no_support_for_static='1'

configure_extra=(--with-tk=${KITCREATOR_DIR}/tk/inst/lib)

function install() {
	${MAKE:-make} tcllibdir="${installdir}/lib" "${make_extra[@]}" install-libraries
}
