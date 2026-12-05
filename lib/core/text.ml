let characters text =
  let rec characters_from index () =
    if index >= String.length text then Seq.Nil
    else
      let decode = String.get_utf_8_uchar text index in
      Seq.Cons
        ( Uchar.utf_decode_uchar decode,
          characters_from (index + Uchar.utf_decode_length decode) )
  in
  characters_from 0

let display_width text = Seq.length (characters text)
