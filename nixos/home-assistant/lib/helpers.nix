{ lib }:
rec {
  triggers = {
    time = at: {
      platform = "time";
      inherit at;
    };

    timeCron = cron: {
      platform = "time_pattern";
      inherit cron;
    };

    state =
      {
        entity_id,
        to ? null,
        from ? null,
        for_duration ? null,
      }:
      {
        platform = "state";
        inherit entity_id;
      }
      // lib.optionalAttrs (to != null) { inherit to; }
      // lib.optionalAttrs (from != null) { inherit from; }
      // lib.optionalAttrs (for_duration != null) { for = for_duration; };

    homeAssistantStart = {
      platform = "homeassistant";
      event = "start";
    };

    sun =
      {
        event,
        offset ? null,
      }:
      {
        platform = "sun";
        inherit event;
      }
      // lib.optionalAttrs (offset != null) { inherit offset; };

    webhook = id: {
      platform = "webhook";
      webhook_id = id;
    };

    # `event_data` narrows a bus event to one entity. Timers announce expiry as
    # a `timer.finished` event rather than a state change, so a state trigger on
    # the timer entity never sees it.
    event =
      {
        event_type,
        event_data ? { },
      }:
      {
        platform = "event";
        inherit event_type;
      }
      // lib.optionalAttrs (event_data != { }) { inherit event_data; };

    mqtt =
      {
        topic,
        payload ? null,
        value_template ? null,
      }:
      {
        platform = "mqtt";
        inherit topic;
      }
      // lib.optionalAttrs (payload != null) { inherit payload; }
      // lib.optionalAttrs (value_template != null) { inherit value_template; };

    zone =
      {
        entity_id,
        zone,
        event,
      }:
      {
        platform = "zone";
        inherit entity_id zone event;
      };

    numericState =
      {
        entity_id,
        above ? null,
        below ? null,
      }:
      {
        platform = "numeric_state";
        inherit entity_id;
      }
      // lib.optionalAttrs (above != null) { inherit above; }
      // lib.optionalAttrs (below != null) { inherit below; };
  };

  conditions = {
    state =
      {
        entity_id,
        state,
        for_duration ? null,
      }:
      {
        condition = "state";
        inherit entity_id state;
      }
      // lib.optionalAttrs (for_duration != null) { for = for_duration; };

    numericState =
      {
        entity_id,
        above ? null,
        below ? null,
      }:
      {
        condition = "numeric_state";
        inherit entity_id;
      }
      // lib.optionalAttrs (above != null) { inherit above; }
      // lib.optionalAttrs (below != null) { inherit below; };

    time =
      {
        after ? null,
        before ? null,
        weekday ? null,
      }:
      {
        condition = "time";
      }
      // lib.optionalAttrs (after != null) { inherit after; }
      // lib.optionalAttrs (before != null) { inherit before; }
      // lib.optionalAttrs (weekday != null) { inherit weekday; };

    sun =
      {
        after_offset ? null,
        before_offset ? null,
      }:
      {
        condition = "sun";
      }
      // lib.optionalAttrs (after_offset != null) { inherit after_offset; }
      // lib.optionalAttrs (before_offset != null) { inherit before_offset; };

    zone =
      { entity_id, zone }:
      {
        condition = "zone";
        inherit entity_id zone;
      };

    template = value_template: {
      condition = "template";
      inherit value_template;
    };

    # Zigbee2MQTT retains the last payload, so Home Assistant replays it on
    # every restart and broker reconnect. Without this guard an mqtt-triggered
    # automation re-fires long after the press. Mirrors the guard in the
    # aqara_mini_switch_t1 blueprint and relies on `advanced.last_seen:
    # ISO_8601`; a payload without that field is let through rather than
    # dropped, so a device missing the setting still works.
    freshMqttPress = maxAgeSeconds: {
      condition = "template";
      value_template = ''
        {{ trigger.payload_json.last_seen is not defined
           or (now().timestamp()
               - (trigger.payload_json.last_seen | as_datetime | as_timestamp))
              < ${toString maxAgeSeconds} }}
      '';
    };

    and = conditions_list: {
      condition = "and";
      conditions = conditions_list;
    };

    or = conditions_list: {
      condition = "or";
      conditions = conditions_list;
    };
  };

  actions = {
    service =
      {
        service,
        entity_id ? null,
        data ? { },
      }:
      {
        inherit service;
      }
      // lib.optionalAttrs (entity_id != null) { inherit entity_id; }
      // lib.optionalAttrs (data != { }) { inherit data; };

    notify =
      {
        service,
        message,
        title ? null,
        data ? { },
      }:
      {
        service = "notify.${service}";
        data = {
          inherit message;
        }
        // lib.optionalAttrs (title != null) { inherit title; }
        // data;
      };

    notifyAllMobile =
      {
        message,
        title ? null,
        data ? { },
      }:
      actions.notify {
        service = "all_mobile";
        inherit message title data;
      };

    # Companion-app push carrying a nested data payload. Needs the legacy
    # notify.mobile_app_<device> service — the notify.send_message entity action
    # drops the nested data the app parses. Re-sending the same tag replaces the
    # earlier notification instead of stacking a second one.
    notifyMobile =
      {
        service,
        message,
        title ? null,
        tag ? null,
        interruptionLevel ? null,
        data ? { },
      }:
      actions.notify {
        inherit service message title;
        data.data =
          lib.optionalAttrs (tag != null) { inherit tag; }
          // lib.optionalAttrs (interruptionLevel != null) {
            push."interruption-level" = interruptionLevel;
          }
          // data;
      };

    # iOS Live Activity / Android Live Update. Gated behind the companion app's
    # Labs flag, which currently ships only in the TestFlight build.
    liveActivity =
      {
        service,
        tag,
        message,
        title ? null,
        data ? { },
      }:
      actions.notifyMobile {
        inherit
          service
          tag
          message
          title
          ;
        data = {
          live_update = true;
        }
        // data;
      };

    clearNotification =
      { service, tag }:
      actions.notify {
        inherit service;
        message = "clear_notification";
        data.data = {
          inherit tag;
        };
      };

    lightTurn =
      {
        entity_id,
        state,
        brightness ? null,
        color_temp ? null,
      }:
      {
        service = if state == "on" then "light.turn_on" else "light.turn_off";
        inherit entity_id;
      }
      // lib.optionalAttrs (brightness != null && state == "on") {
        data = {
          inherit brightness;
        }
        // lib.optionalAttrs (color_temp != null) { inherit color_temp; };
      };

    switchTurn =
      { entity_id, state }:
      {
        service = if state == "on" then "switch.turn_on" else "switch.turn_off";
        inherit entity_id;
      };

    switchToggle = entity_id: {
      service = "switch.toggle";
      inherit entity_id;
    };

    # `timer.start` on an already-running timer restarts it from its full
    # duration. That is the point: it re-phases a cycle instead of inheriting
    # whatever was left of the current half-period.
    timerStart = entity_id: {
      service = "timer.start";
      inherit entity_id;
    };

    timerCancel = entity_id: {
      service = "timer.cancel";
      inherit entity_id;
    };

    delay = seconds: {
      delay = { inherit seconds; };
    };

    # Leaving privacy has to re-assert the mic level and record mode by hand:
    # Protect replays what it stashed on the privacy switch, but drops the
    # replay often enough to leave a camera muted and not recording. The delay
    # is what makes this work — without it a late replay of the stashed values
    # lands on top of these writes and undoes them.
    cameraPrivacyOff =
      camera:
      [
        (actions.switchTurn {
          entity_id = camera.privacy;
          state = "off";
        })
      ]
      ++ lib.optional (camera ? statusLight) (
        actions.switchTurn {
          entity_id = camera.statusLight;
          state = "on";
        }
      )
      ++ [
        (actions.delay 5)

        (actions.service {
          service = "number.set_value";
          entity_id = camera.microphone;
          data.value = 100;
        })

        (actions.service {
          service = "select.select_option";
          entity_id = camera.recording;
          data.option = "always";
        })
      ];

    # Entering privacy needs no such care: Protect zeroes the mic itself on the
    # way in, and the record mode is pinned here only so a camera cannot keep
    # recording if Protect is slow to apply privacy.
    cameraPrivacyOn =
      camera:
      [
        (actions.switchTurn {
          entity_id = camera.privacy;
          state = "on";
        })
      ]
      ++ lib.optional (camera ? statusLight) (
        actions.switchTurn {
          entity_id = camera.statusLight;
          state = "off";
        }
      )
      ++ [
        (actions.service {
          service = "select.select_option";
          entity_id = camera.recording;
          data.option = "never";
        })
      ];

    waitForTrigger =
      {
        trigger,
        timeout ? null,
      }:
      {
        wait_for_trigger = trigger;
      }
      // lib.optionalAttrs (timeout != null) { inherit timeout; };

    sceneActivate = scene: {
      service = "scene.turn_on";
      entity_id = "scene.${scene}";
    };

    backup = {
      service = "backup.create";
    };
  };

  sequence = actions_list: actions_list;

  parallel = actions_list: {
    parallel = actions_list;
  };

  choose =
    {
      conditions_list,
      actions_list,
      default_actions ? [ ],
    }:
    {
      choose = lib.zipListsWith (cond: act: {
        conditions = cond;
        sequence = act;
      }) conditions_list actions_list;
    }
    // lib.optionalAttrs (default_actions != [ ]) { default = default_actions; };
}
