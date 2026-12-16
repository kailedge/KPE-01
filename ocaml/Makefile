# Build the KPE-01 assembler with the OCaml compiler directly.
# A dune project is also provided; either build path produces kpeasm.
OCAMLOPT ?= ocamlopt
OCAMLC   ?= ocamlc

kpeasm: isa.ml parser.ml main.ml
	$(OCAMLOPT) -o kpeasm isa.ml parser.ml main.ml

byte: isa.ml parser.ml main.ml
	$(OCAMLC) -o kpeasm isa.ml parser.ml main.ml

clean:
	rm -f kpeasm *.cmi *.cmx *.o *.cmo
