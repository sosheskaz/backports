# Rust's own binaries in place of the lang/rust recipe, which compiles Rust for
# hours whenever the distribution doesn't offer the exact package that a ports
# tree wants. scripts/lib/pkg-build-ports.sh adds DISTVERSION and the distinfo.
PORTNAME=	rust
CATEGORIES=	lang
MASTER_SITES=	https://static.rust-lang.org/dist/
DISTFILES=	rustc-${_RELEASE}${EXTRACT_SUFX} \
		cargo-${_RELEASE}${EXTRACT_SUFX} \
		rust-std-${_RELEASE}${EXTRACT_SUFX}
DIST_SUBDIR=	backports-rust

MAINTAINER=	sosheskaz@users.noreply.github.com
COMMENT=	Rust compiler for building this catalog
WWW=		https://www.rust-lang.org/

# Packages copy these texts, for the standard library that is linked into them.
LICENSE=	APACHE20 MIT
LICENSE_COMB=	dual
LICENSE_FILE_APACHE20=	${WRKSRC}/LICENSE-APACHE
LICENSE_FILE_MIT=	${WRKSRC}/LICENSE-MIT

ONLY_FOR_ARCHS=	amd64

USES=		tar:xz
NO_BUILD=	yes
WRKSRC=		${WRKDIR}/rustc-${_RELEASE}

_TARGET=	x86_64-unknown-freebsd
_RELEASE=	${DISTVERSION}-${_TARGET}

do-install:
	${MKDIR} ${STAGEDIR}${PREFIX}
.for dir in rustc-${_RELEASE}/rustc cargo-${_RELEASE}/cargo rust-std-${_RELEASE}/rust-std-${_TARGET}
	cd ${WRKDIR}/${dir} && for part in bin lib libexec; do \
		[ ! -d $$part ] || ${CP} -R $$part ${STAGEDIR}${PREFIX}/; \
	done
.endfor
	cd ${STAGEDIR}${PREFIX} && ${FIND} bin lib libexec -not -type d >> ${TMPPLIST}

# The binaries are made for an older FreeBSD release. Find out here whether they
# work on this one, before the packages that need them.
post-install:
	${ECHO_CMD} 'fn main() { println!("{}", std::env::args().count()) }' > ${WRKDIR}/try.rs
	${STAGEDIR}${PREFIX}/bin/cargo --version
	${STAGEDIR}${PREFIX}/bin/rustc -o ${WRKDIR}/try ${WRKDIR}/try.rs
	[ "$$(${WRKDIR}/try)" = 1 ]

.include <bsd.port.mk>
