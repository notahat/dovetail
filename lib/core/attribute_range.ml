type limit = { value : Scalar.value; is_included : bool }

type limits = {
  attribute_name : string;
  lower : limit option;
  upper : limit option;
}

type t = { equalities : (string * Scalar.value) list; limits : limits option }

let attribute_names { equalities; limits } =
  List.map fst equalities
  @ List.map (fun limits -> limits.attribute_name) (Option.to_list limits)
