# Diagram demo

Open this file in Neovim to try the diagram support (config/diagrams.lua).

* **Ghostty / rex / kitty:** every diagram below is drawn as an image under its
  code. `<leader>ti` toggles that for this buffer.
* **Any terminal:** put the cursor inside a block and press `<leader>cv` for the
  preview split (it redraws on save, and pressing it again closes it). `<leader>cV`
  opens the diagram in the system viewer.

Tools: `nvim -l scripts/offline.lua tools` (plantuml, mermaid-ascii), plus
ImageMagick, `mmdc`, Graphviz and `rsvg-convert` (see README, "Diagrams").

## Mermaid

A flowchart. This also has a text version (mermaid-ascii), so `<leader>cv` works
in Alacritty and Windows Terminal too:

```mermaid
graph LR
    Edit[Edit code] --> Build{Build OK?}
    Build -->|yes| Run[Run with F5]
    Build -->|no| Fix[Fix errors in quickfix]
    Fix --> Edit
```

A sequence diagram (also has a text version):

```mermaid
sequenceDiagram
    participant N as Neovim
    participant L as rust-analyzer
    N->>L: textDocument/didChange
    L-->>N: publishDiagnostics
    N->>L: textDocument/completion
    L-->>N: completion items
```

A class diagram (image only):

```mermaid
classDiagram
    class Shape {
        <<interface>>
        +area() f64
    }
    class Circle {
        +radius: f64
        +area() f64
    }
    class Rect {
        +w: f64
        +h: f64
        +area() f64
    }
    Shape <|.. Circle
    Shape <|.. Rect
```

## PlantUML (UML)

A sequence diagram. `@startuml`/`@enduml` are optional in Markdown blocks.
This one also has a text version (`plantuml -tutxt`):

```plantuml
actor User
participant "F5 / :Run" as Run
participant overseer
User -> Run: press F5
Run -> overseer: new task (cargo run)
overseer --> User: live log + notification
alt build fails
  overseer --> User: errors beside the log
end
```

A class diagram (image only; text-only terminals open the system viewer):

```plantuml
@startuml
abstract class Renderer {
  +render(kind, fmt, text)
}
class PlantUml
class Mermaid
class Graphviz
class Svg
Renderer <|-- PlantUml
Renderer <|-- Mermaid
Renderer <|-- Graphviz
Renderer <|-- Svg
@enduml
```

An activity diagram:

```puml
start
:Open file;
if (Terminal has images?) then (yes)
  :Draw inline;
elseif (Text renderer?) then (yes)
  :Show text art;
else (no)
  :Open system viewer;
endif
stop
```

UML inside a code comment: `<leader>cv` also works on this, in any language.
The `///` prefixes are stripped before rendering:

```cpp
/// @startuml
/// [Editor] --> [LSP client]
/// [LSP client] --> [clangd]
/// [Editor] --> [Task runner]
/// @enduml
void setup();
```

## Graphviz

```dot
digraph config {
    rankdir=LR;
    node [shape=box, style=rounded];
    "init.lua" -> "config.pack" -> "vim.pack";
    "init.lua" -> "config.plugins.*";
    "init.lua" -> "config.diagrams" -> "snacks.image";
}
```

## SVG

An inline ```` ```svg ```` block:

```svg
<svg viewBox="0 0 200 60" width="200" height="60">
  <rect x="2" y="2" width="196" height="56" rx="10" fill="#fde68a" stroke="#92400e" stroke-width="3"/>
  <circle cx="32" cy="30" r="14" fill="#dc2626"/>
  <circle cx="72" cy="30" r="14" fill="#f59e0b"/>
  <circle cx="112" cy="30" r="14" fill="#16a34a"/>
  <text x="138" y="37" font-family="sans-serif" font-size="18" fill="#92400e">svg</text>
</svg>
```

An image link to an `.svg` file. Open `demo/logo.svg` itself to edit it, with the
render beside it (`<leader>cv`):

![logo](logo.svg)

## Math

Inline $e^{i\pi} + 1 = 0$, and a block:

$$
\int_0^1 x^2\,dx = \frac{1}{3}
$$
