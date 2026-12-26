type t = { attribute_names : string list; is_for_key : bool }

let holds_rows { is_for_key; _ } = is_for_key
let can_find_limits { is_for_key; _ } = is_for_key

let finds_one_row { attribute_names; is_for_key } names =
  is_for_key && List.compare_lengths names attribute_names = 0
