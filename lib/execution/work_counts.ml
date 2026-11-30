type t = {
  mutable rows_scanned : int;
  mutable key_lookups : int;
  mutable row_pairs : int;
}

let create () = { rows_scanned = 0; key_lookups = 0; row_pairs = 0 }

let record_scanned_row work_counts =
  work_counts.rows_scanned <- work_counts.rows_scanned + 1

let record_key_lookup work_counts =
  work_counts.key_lookups <- work_counts.key_lookups + 1

let record_row_pair work_counts =
  work_counts.row_pairs <- work_counts.row_pairs + 1

let format formatter { rows_scanned; key_lookups; row_pairs } =
  Format.fprintf formatter "rows scanned: %d, key lookups: %d, row pairs: %d"
    rows_scanned key_lookups row_pairs
