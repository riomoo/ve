;;; ve theme - Guile Scheme
;;; Read as data, never evaluated. Entries can be (name value),
;;; (name . value), alists, or (define name value) forms.

(theme
  (special
    (background "#1b1e2c")
    (foreground "#bfbcb7")
    (cursor     "#bfbcb7"))

  (colors
    (color0  . "#1b1e2c")
    (color1  . "#314C52")
    (color2  . "#395E62")
    (color3  . "#8F7548")    ; brass
    (color4  . "#446B6E")
    (color5  . "#A34346")
    (color6  . "#A55354")
    (color7  . "#bfbcb7")
    (color8  . "#858380")
    (color9  . "#9A5E42")    ; copper
    (color10 . "#68744A")    ; moss
    (color11 . "#8F7548")    ; brass
    (color12 . "#56658C")    ; slate
    (color13 . "#7A5470")    ; mauve
    (color14 . "#A55354")
    (color15 . "#bfbcb7"))

  (surface
    (ink1    "#232637")      ; bar / panel background
    (ink2    "#2B2F42")      ; selection, current line
    (ink3    "#363B50")      ; borders, inactive elements
    (comment "#4E5259"))     ; comments, line numbers

  ;; Bare symbols refer to palette entries; strings can be hex colors.
  (roles
    (keyword  color13)
    (string   color10)
    (number   color9)
    (type     color11)
    (function color12)
    (search   "#8F7548")))
