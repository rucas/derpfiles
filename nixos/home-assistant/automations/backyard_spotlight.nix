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

  # The door counts as activity alongside the camera because the camera barely
  # sees the patio: people go in and out without it ever reporting motion. The
  # spotlight's own on-time counts too, so switching it on by hand buys a full
  # five minutes instead of whatever was left since the last motion.
  quietStates = [
    {
      entity_id = backyard.motion;
      state = "off";
    }
    {
      entity_id = patioDoor;
      state = "off";
    }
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
      description = "When it is dark, turn the spotlight on for backyard motion or the patio door opening. Turn it off after 5 minutes with no motion and the door closed, however it was turned on.";

      # Only the startup branch waits, and new activity should cancel that wait.
      mode = "restart";

      triggers = [
        (
          triggers.state {
            entity_id = [
              backyard.motion
              patioDoor
            ];
            to = "on";
          }
          // {
            id = "activity";
          }
        )
      ]
      # Whichever of the three settles last is the one that finds them all quiet.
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
                # The camera reports false motion 5-10 seconds after it switches
                # to night mode, so a bare "is dark" would light up every dusk.
                (conditions.state {
                  entity_id = backyard.isDark;
                  state = "on";
                  for_duration = "00:01:00";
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
