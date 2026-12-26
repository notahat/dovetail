type t = { attribute_names : string list; is_for_key : bool }

let holds_rows { is_for_key; _ } = is_for_key
let reads_per_match index = if holds_rows index then 1 else 2
let can_find_limits { is_for_key; _ } = is_for_key

let is_whole_key { attribute_names; is_for_key } names =
  is_for_key && List.compare_lengths names attribute_names = 0
