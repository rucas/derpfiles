{ lib, ... }:
let
  haLib = import ../lib { inherit lib; };
  inherit (haLib)
    entities
    actions
    conditions
    triggers
    mkMultiTriggerAutomation
    ;

  inherit (entities) backyard;
  inherit (entities.openingSensors) patioDoor;

  quietMinutes = 5;
  quietFor = "00:0${toString quietMinutes}:00";

  firedBy = id: {
    condition = "trigger";
    inherit id;
  };

  # Plain motion is left out on purpose. Good Night switching the spotlight off
  # registers as motion, which would switch it straight back on. The door is here
  # because the camera barely sees the patio.
  turnsOn = backyard.detections ++ [ patioDoor ];

  # Plain motion does keep the light on, since the detections miss some real
  # movement and would leave someone in the dark. The spotlight's own on-time
  # counts too, so switching it on by hand buys a full five minutes instead of
  # whatever was left since the last motion.
  quietStates =
    map (entity_id: {
      inherit entity_id;
      state = "off";
    }) (turnsOn ++ [ backyard.motion ])
    ++ [
      {
        entity_id = backyard.spotlight;
        state = "on";
      }
    ];
in
{
  services.home-assistant.config."automation manual" = [
    (mkMultiTriggerAutomation {
      id = "backyard_spotlight";
      alias = "Backyard Spotlight";
      description = "When it is dark, turn the spotlight on for a person or animal in the backyard or the patio door opening. Turn it off after 5 minutes with no motion and the door closed, however it was turned on.";

      # Only the startup branch waits, and new activity should cancel that wait.
      mode = "restart";

      triggers = [
        (
          triggers.state {
            entity_id = turnsOn;
            to = "on";
          }
          // {
            id = "activity";
          }
        )
      ]
      # Whichever of these settles last is the one that finds them all quiet.
      ++ map (
        { entity_id, state }:
        triggers.state {
          inherit entity_id;
          to = state;
          for_duration = quietFor;
        }
        // {
          id = "quiet";
        }
      ) quietStates
      ++ [ (triggers.homeAssistantStart // { id = "startup"; }) ];

      action = [
        {
          choose = [
            {
              conditions = [
                (firedBy "activity")
                (conditions.state {
                  entity_id = backyard.isDark;
                  state = "on";
                })
              ];
              sequence = [
                (actions.switchTurn {
                  entity_id = backyard.spotlight;
                  state = "on";
                })
              ];
            }

            {
              conditions = [
                (firedBy [
                  "quiet"
                  "startup"
                ])
              ];
              sequence = [
                # A restart drops the pending `for:` triggers, and nothing would
                # re-arm them until the next motion, so wait the period out here.
                {
                  "if" = [ (firedBy "startup") ];
                  "then" = [ (actions.delay (quietMinutes * 60)) ];
                }
              ]
              ++ map (quiet: conditions.state (quiet // { for_duration = quietFor; })) quietStates
              ++ [
                (actions.switchTurn {
                  entity_id = backyard.spotlight;
                  state = "off";
                })
              ];
            }
          ];
        }
      ];
    })
  ];
}
