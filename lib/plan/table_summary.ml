open Dovetail_core

type t = {
  declaration : Table_declaration.t;
  row_count : int Lazy.t;
  find_index_with_fewest_reads :
    limit:int ->
    (Index.t * Attribute_range.t) list ->
    (Index.t * Attribute_range.t) option;
}
