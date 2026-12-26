open Dovetail_core

type t = { declaration : Table_declaration.t; row_count : int Lazy.t }
