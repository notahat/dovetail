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

let to_string { equalities; limits } =
  let describe name operator value = name ^ operator ^ Scalar.to_string value in
  let describe_limit name operator { value; is_included } =
    describe name (if is_included then operator ^ "=" else operator) value
  in
  let describe_limits { attribute_name; lower; upper } =
    List.map (describe_limit attribute_name ">") (Option.to_list lower)
    @ List.map (describe_limit attribute_name "<") (Option.to_list upper)
  in
  String.concat ", "
    (List.map (fun (name, value) -> describe name "=" value) equalities
    @ List.concat_map describe_limits (Option.to_list limits))
