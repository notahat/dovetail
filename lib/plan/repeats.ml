let remove_by ~key items =
  let keep_if_new (kept, kept_keys) item =
    let item_key = key item in
    if List.mem item_key kept_keys then (kept, kept_keys)
    else (item :: kept, item_key :: kept_keys)
  in
  let kept, _kept_keys = List.fold_left keep_if_new ([], []) items in
  List.rev kept

let remove items = remove_by ~key:Fun.id items

let find items =
  let rec walk seen repeats = function
    | [] -> List.rev repeats
    | item :: rest ->
        if List.mem item seen then walk seen (item :: repeats) rest
        else walk (item :: seen) repeats rest
  in
  walk [] [] items
