; extends
; Extra diagram blocks for snacks.image (config/diagrams.lua). snacks itself
; handles ```mermaid and ```math.

(fenced_code_block
  (info_string (language) @lang)
  (#any-of? @lang "plantuml" "puml" "uml")
  (code_fence_content) @image.content
  (#set! image.ext "chart.puml")
) @image

(fenced_code_block
  (info_string (language) @lang)
  (#any-of? @lang "dot" "graphviz")
  (code_fence_content) @image.content
  (#set! image.ext "chart.dot")
) @image

(fenced_code_block
  (info_string (language) @lang)
  (#any-of? @lang "svg" "xml")
  (code_fence_content) @image.content
  (#lua-match? @image.content "^%s*<svg")
  (#set! image.ext "chart.svg")
) @image
