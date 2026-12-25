extends RefCounted
## The shipped definitions with the iron beetle in a scale armour over a thinner shell, as hard
## to get through together as the shipped one, and with nothing in its body. Nobody in the game wears anything
## yet (#120): this stands in for whoever will, so that a drop beside the body stays played.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const BARE := """"depth_hundredths_mm": 282
        },
        {
          "of": "flesh",
          "depth_hundredths_mm": 300
        }
      ],
      "gear": null,
      "remains": {
        "item": "chitin_scrap",
        "least_count": 1,
        "most_count": 2
      },"""
const CLAD := """"depth_hundredths_mm": 63
        },
        {
          "of": "flesh",
          "depth_hundredths_mm": 300
        }
      ],
      "gear": {
        "item": "scale_armor",
        "material": "iron"
      },
      "remains": null,"""


## Has every new game, save and resume read them, from a copy in `folder`. "" or what failed.
static func put(folder: String) -> String:
	return EditedContent.put(folder.path_join("clad_definitions"), {"enemies/enemies": [BARE, CLAD]})
