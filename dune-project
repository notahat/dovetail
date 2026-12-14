(lang dune 3.25)

(name dovetail)

(generate_opam_files true)

(source
 (github notahat/dovetail))

(license MIT)

(authors "Pete Yandell <pete@notahat.com>")

(maintainers "Pete Yandell <pete@notahat.com>")

(package
 (name dovetail)
 (synopsis "A relational database built on top of LMDB")
 (description
  "Dovetail is a learning-first relational database in OCaml. It implements relational algebra and is queryable via two languages: a pipeline-style RA language and SQL, both compiling to a shared algebraic IR.")
 (depends
  (ocaml
   (>= 5.5))
  (dune
   (>= 3.25))
  lmdb
  angstrom
  linenoise
  uuidm
  (alcotest :with-test)
  (odoc :with-doc)))
