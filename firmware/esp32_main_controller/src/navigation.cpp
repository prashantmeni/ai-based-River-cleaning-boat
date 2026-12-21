#include "navigation.h"
#include "motor.h"
#include "obstacle.h"
#include "conveyor.h"
#include "safety.h"
#include "serial_rx.h"
#include "protocol.h"
#include "gps.h"

Navigation::Navigation()
    : _motors(nullptr), _obs(nullptr), _conv(nullptr), _safety(nullptr),
      _rx(nullptr), _gps(nullptr),
      _state(NAV_BOOT), _autonomous(false),
      _state_enter_ms(0), _last_detection_ms(0), _consec_detections(0),
      _have_detection(false), _manual_end_ms(0),
      _manual_left_dir(0), _manual_left_pwm(0),
      _manual_right_dir(0), _manual_right_pwm(0),
      _manual_active(false),
      _counted_class(0), _last_count_ms(0), _conv_collection_started_ms(0),
      _bin_distance_before_collect(-1.0f) {
    memset(&_last_detection, 0, sizeof(_last_detection));
    memset(_waste_counts, 0, sizeof(_waste_counts));
}

Navigation::~Navigation() {}

void Navigation::attach(MotorDriver *motors, ObstacleSensors *obs,
                        Conveyor *conv, Safety *safety, SerialRx *rx,
                        GPS *gps) {
    _motors = motors; _obs = obs; _conv = conv; _safety = safety; _rx = rx;
    _gps = gps;
}

const char *Navigation::state_name() const {
    switch (_state) {
        case NAV_BOOT: return "BOOT";
        case NAV_SELF_TEST: return "SELF_TEST";
        case NAV_IDLE: return "IDLE";
        case NAV_SEARCH: return "SEARCH";
        case NAV_TARGET_DETECTED: return "TARGET_DETECTED";
        case NAV_ALIGN: return "ALIGN";
        case NAV_APPROACH: return "APPROACH";
        case NAV_COLLECT: return "COLLECT";
        case NAV_VERIFY_COLLECT: return "VERIFY_COLLECT";
        case NAV_TARGET_LOST: return "TARGET_LOST";
        case NAV_OBSTACLE_AVOID: return "OBSTACLE_AVOID";
        case NAV_FAULT: return "FAULT";
        case NAV_EMERGENCY_STOP: return "EMERGENCY_STOP";
        default: return "UNKNOWN";
    }
}

void Navigation::transition(nav_state_t next) {
    _state = next;
    _state_enter_ms = millis();
}

void Navigation::manual_stop() {
    _manual_active = false;
    _manual_end_ms = 0;
    if (_motors) _motors->stop();
    if (_conv) _conv->stop();
}

void Navigation::manual_forward(uint8_t pwm, uint32_t duration_ms) {
    _manual_active = true;
    if (duration_ms > 0) _manual_end_ms = millis() + duration_ms;
    else _manual_end_ms = 0;   /* continuous: runs until explicit STOP */
    _manual_left_dir = 1; _manual_left_pwm = pwm;
    _manual_right_dir = 1; _manual_right_pwm = pwm;
    _autonomous = false;
}

void Navigation::manual_turn(int8_t dir, uint8_t pwm, uint32_t duration_ms) {
    _manual_active = true;
    if (duration_ms > 0) _manual_end_ms = millis() + duration_ms;
    else _manual_end_ms = 0;   /* continuous: runs until explicit STOP */
    if (dir > 0) { _manual_left_dir = 1; _manual_right_dir = -1; }
    else if (dir < 0) { _manual_left_dir = -1; _manual_right_dir = 1; }
    else { _manual_left_dir = 0; _manual_right_dir = 0; }
    _manual_left_pwm = pwm; _manual_right_pwm = pwm;
    _autonomous = false;
}

void Navigation::conveyor_on() {
    if (_conv) _conv->start_collection();
    _autonomous = false;
}
void Navigation::conveyor_off() {
    if (_conv) _conv->stop();
    _autonomous = false;
}

void Navigation::set_autonomous(bool on) {
    _autonomous = on;
    _manual_active = false;
    _manual_end_ms = 0;
    if (!on) {
        /* Clear detection state so stale detections don't immediately
         * retrigger autonomy when re-enabled. */
        _have_detection = false;
        _consec_detections = 0;
        memset(&_last_detection, 0, sizeof(_last_detection));
        if (_motors) _motors->stop();
    }
}

void Navigation::on_detection(const ai_detection_payload_t *det) {
    if (!det) return;
    uint32_t now = millis();
    /* Gap since the previous detection frame: large gap = the object
     * left the view (or the link dropped) → a later sighting of the
     * same class counts as a new item. */
    uint32_t gap = _last_detection_ms ? (now - _last_detection_ms)
                                      : 0xFFFFFFFFu;
    _last_detection = *det;
    _last_detection_ms = now;
    _have_detection = true;
    if (det->confidence >= CONFIDENCE_THRESHOLD &&
        det->inference_status == INF_STATUS_OK) {
        _consec_detections++;

        /* Per-class waste counting: accepted detections only. */
        uint8_t cls = det->class_id;
        if (cls >= 1 && cls <= 3) {
            bool new_item = (cls != _counted_class) ||
                            (gap >= WASTE_GAP_RECOUNT_MS);
            bool cooled = (now - _last_count_ms) >= WASTE_COUNT_COOLDOWN_MS;
            if (new_item && cooled && _waste_counts[cls] < 0xFFFF) {
                _waste_counts[cls]++;
                _counted_class = cls;
                _last_count_ms = now;
            }
        }
    } else {
        _consec_detections = 0;   /* low confidence: reset consecutive count */
    }
}

void Navigation::on_no_detection(const ai_no_detection_payload_t *nd) {
    (void)nd;
    _consec_detections = 0;
    /* Do NOT clear _have_detection immediately; freshness window decides. */
}

void Navigation::on_health(const ai_health_payload_t *h) {
    (void)h;
    /* Could log camera/inference health for telemetry. */
}

void Navigation::on_diag_command(uint8_t cmd, uint8_t value, uint16_t duration_ms) {
    /* If duration_ms == 0, run continuously until explicit stop command. */
    _autonomous = false;
    if (duration_ms == 0) {
        _manual_end_ms = 0;
    } else {
        _manual_end_ms = millis() + duration_ms;
    }
    _manual_left_dir = 0; _manual_left_pwm = 0;
    _manual_right_dir = 0; _manual_right_pwm = 0;

    switch (cmd) {
        case DIAG_CMD_STOP:
            /* value=0 plain stop; value=1 remote E-STOP latch (firmware
             * enforced: NAV_EMERGENCY_STOP until cleared); value=2 clear. */
            if (value == 1 && _safety) _safety->emergency_stop();
            else if (value == 2 && _safety) _safety->clear_fault(0xFF);
            if (_motors) _motors->stop();
            _manual_active = false;
            break;
        case DIAG_CMD_FORWARD:
            manual_forward(value, duration_ms);
            break;
        case DIAG_CMD_TURN_LEFT:
            manual_turn(-1, value, duration_ms);
            break;
        case DIAG_CMD_TURN_RIGHT:
            manual_turn(1, value, duration_ms);
            break;
        case DIAG_CMD_CONVEYOR_ON:
            if (_conv) _conv->start_collection();
            break;
        case DIAG_CMD_CONVEYOR_OFF:
            if (_conv) _conv->stop();
            break;
        case DIAG_CMD_AUTONOMOUS_ON:
            /* Reject autonomy if E-STOP is latched; safety faults preempt
             * motors anyway, but prevent the confusing "autonomous" state
             * while the boat is held in emergency stop. */
            if (_safety && _safety->in_emergency()) {
                break;
            }
            set_autonomous(true);
            break;
        case DIAG_CMD_AUTONOMOUS_OFF:
            set_autonomous(false);
            break;
        case DIAG_CMD_MOTOR_LEFT:
            /* Test left motor only: dir=forward, pwm=value, right=off.
             * Bounded by duration_ms; continuous if 0. */
            _manual_active = true;
            _manual_end_ms = (duration_ms > 0) ? (millis() + duration_ms) : 0;
            _manual_left_dir = 1; _manual_left_pwm = value;
            _manual_right_dir = 0; _manual_right_pwm = 0;
            _autonomous = false;
            break;
        case DIAG_CMD_MOTOR_RIGHT:
            /* Test right motor only: left=off, dir=forward, pwm=value. */
            _manual_active = true;
            _manual_end_ms = (duration_ms > 0) ? (millis() + duration_ms) : 0;
            _manual_left_dir = 0; _manual_left_pwm = 0;
            _manual_right_dir = 1; _manual_right_pwm = value;
            _autonomous = false;
            break;
        default:
            break;
    }
}

void Navigation::update() {
    uint32_t now = millis();

    /* Manual command expiry: bounded commands time out; continuous
     * commands (duration 0, _manual_end_ms == 0) stay active until a
     * STOP clears _manual_active. */
    if (_manual_end_ms != 0 && now >= _manual_end_ms) {
        _manual_end_ms = 0;
        _manual_active = false;
        if (_motors) _motors->stop();
        _autonomous = false;
    }

    /* Ultrasonic sensors are used ONLY for bin status (left sensor on GPIO 32/33),
     * NOT for obstacle avoidance or movement blocking. Read them to keep
     * bin_distance_cm fresh for telemetry, but never let them stop the boat. */
    if (_obs) {
        _obs->read();
        if (_safety) _safety->set_sensors_bad(false);
    }

    /* Comms-loss becomes a latched fault bit so the fatal preemption below
     * forces NAV_FAULT (motors/conveyor off) — matches the documented
     * "communication loss => safe stop" behaviour. Clears automatically
     * when frames resume. */
    if (_rx && _safety) _safety->set_comms_lost(!_rx->comms_alive());

    /* GPS no-fix fault (advisory only — does not stop motors).
     * Set when no valid fix for GPS_NO_FIX_FAULT_MS; cleared when fix returns. */
    if (_gps && _safety) {
        bool gps_no_fix = !_gps->has_fix() &&
                          (_gps->fix_age_ms() > GPS_NO_FIX_FAULT_MS);
        _safety->set_gps_no_fix(gps_no_fix);
    }

    /* Fatal faults preempt everything. Emergency stop and watchdog are
     * hard faults. COMMS_LOST is still reported in telemetry/fault_flags
     * (so the dashboard shows the link is down) but it does not latch
     * safe-stop: an operator must still be able to drive the boat back
     * manually when the CAM link is down. FAULT_SENSOR_BAD and
     * FAULT_GPS_NO_FIX are advisory only. */
    bool fatal = _safety &&
        (_safety->in_emergency() ||
         (_safety->fault_flags() & FAULT_WATCHDOG) != 0);
    if (fatal) {
        if (_state != NAV_EMERGENCY_STOP && _state != NAV_FAULT) {
            transition(_safety->in_emergency() ? NAV_EMERGENCY_STOP : NAV_FAULT);
        }
        if (_motors) _motors->stop();
        if (_conv) _conv->stop();
        if (_rx) _rx->update(); /* keep draining serial */
        return;
    }

    /* Recoverable fault state: leave it once faults have cleared. */
    if (_state == NAV_FAULT && _safety && _safety->fault_flags() == 0) {
        transition(NAV_IDLE);
    }
    /* Emergency latch released (remote reset or clear_fault): recover. */
    if (_state == NAV_EMERGENCY_STOP && _safety && !_safety->in_emergency()) {
        transition(NAV_IDLE);
    }

    /* Autonomy turned off (AUTO OFF, manual command, or manual expiry):
     * leave autonomous-only states immediately so the boat never keeps
     * searching/driving under stale autonomy. NAV_IDLE stops motors. */
    if (!_autonomous) {
        switch (_state) {
            case NAV_SEARCH:
            case NAV_TARGET_DETECTED:
            case NAV_ALIGN:
            case NAV_APPROACH:
            case NAV_COLLECT:
            case NAV_VERIFY_COLLECT:
            case NAV_TARGET_LOST:
            case NAV_OBSTACLE_AVOID:
                if (_conv) _conv->stop();
                transition(NAV_IDLE);
                break;
            default:
                break;
        }
    }

    /* Always drain incoming AI serial messages (non-blocking). */
    if (_rx) _rx->update();

    /* Comms-loss handling: invalidate stale detections. */
    bool comms_ok = _rx && _rx->comms_alive();
    if (!comms_ok) {
        if (now - _last_detection_ms > COMMS_TIMEOUT_MS) {
            _have_detection = false;
        }
    }

    /* Staleness: a detection older than FRESHNESS_MS is not valid. */
    if (_have_detection &&
        (now - _last_detection_ms > DETECTION_FRESHNESS_MS)) {
        _have_detection = false;
    }

    /* --- State machine --- */
    switch (_state) {
        case NAV_BOOT:
            transition(NAV_SELF_TEST);
            break;

        case NAV_SELF_TEST:
            /* Peripherals already initialised in setup. Move to IDLE. */
            transition(NAV_IDLE);
            break;

        case NAV_IDLE:
            if (_motors) _motors->stop();
            if (_conv) _conv->update();
            if (_autonomous) transition(NAV_SEARCH);
            break;

        case NAV_SEARCH:
            if (!comms_ok) {
                /* Link lost: hold position, do not keep spinning. */
                if (_motors) _motors->stop();
                if (_conv) _conv->stop();
                break;
            }
            if (!_have_detection) {
                /* Safe search: keep turning left to scan. Ultrasonic sensors
                 * are not used for obstacle avoidance (bin status only). */
                if (_motors) {
                    if (_obs && _obs->left_valid()) {
                        _motors->turn_left(SEARCH_SPEED_PWM);
                    } else if (_obs && _obs->right_valid()) {
                        _motors->turn_right(SEARCH_SPEED_PWM);
                    } else {
                        /* Both sensors removed: keep turning left to scan. */
                        _motors->turn_left(SEARCH_SPEED_PWM);
                    }
                }
                if (_conv) _conv->stop();
                break;
            }
            /* Fresh detection present -> confirm target. */
            if (_consec_detections >= CONSECUTIVE_DETECTIONS) {
                transition(NAV_TARGET_DETECTED);
            }
            break;

        case NAV_TARGET_DETECTED: {
            if (!_have_detection) {
                transition(NAV_TARGET_LOST);
                break;
            }
            if (_last_detection.confidence < CONFIDENCE_THRESHOLD) {
                transition(NAV_SEARCH);
                break;
            }
            /* Decide alignment from center_x (-500..+500). */
            int16_t cx = _last_detection.center_x;
            if (cx > STEERING_DEADBAND) transition(NAV_ALIGN);
            else if (cx < -STEERING_DEADBAND) transition(NAV_ALIGN);
            else transition(NAV_APPROACH);
            break;
        }

        case NAV_ALIGN: {
            if (!_have_detection) { transition(NAV_TARGET_LOST); break; }
            int16_t cx = _last_detection.center_x;
            int8_t steer = 0;
            uint8_t pwm = 0;
            if (cx > STEERING_DEADBAND) {
                steer = 1;   /* turn right */
                pwm = (uint8_t)(STEERING_GAIN * cx / 1000);
            } else if (cx < -STEERING_DEADBAND) {
                steer = -1;  /* turn left */
                pwm = (uint8_t)(STEERING_GAIN * (-cx) / 1000);
            }
            if (pwm > MAX_STEER_PWM) pwm = MAX_STEER_PWM;
            if (pwm < MIN_MOTOR_PWM && pwm != 0) pwm = MIN_MOTOR_PWM;
            if (_motors) {
                if (steer > 0) _motors->turn_right(pwm);
                else if (steer < 0) _motors->turn_left(pwm);
                else _motors->stop();
            }
            if (steer == 0) transition(NAV_APPROACH);
            break;
        }

        case NAV_APPROACH: {
            if (!_have_detection) { transition(NAV_TARGET_LOST); break; }
            if (_motors) _motors->forward(APPROACH_SPEED_PWM);
            /* Re-align if target drifts off centre. */
            int16_t cx = _last_detection.center_x;
            if (cx > STEERING_DEADBAND || cx < -STEERING_DEADBAND)
                transition(NAV_ALIGN);
            /* When centered and close enough, move to COLLECT. */
            else if (abs(cx) <= STEERING_DEADBAND) {
                transition(NAV_COLLECT);
            }
            break;
        }

        case NAV_COLLECT: {
            if (!_have_detection) { transition(NAV_TARGET_LOST); break; }
            /* Start conveyor when we reach the waste target. */
            if (_conv && !_conv->running()) {
                _conv->start_collection();
                _conv_collection_started_ms = now;
                /* Record bin level before collection for verification later. */
                if (_obs && _obs->left_valid()) {
                    _bin_distance_before_collect = _obs->left_cm();
                } else {
                    _bin_distance_before_collect = -1.0f;
                }
            }
            /* Steer toward target using center_x while approaching. */
            int16_t cx = _last_detection.center_x;
            if (cx > STEERING_DEADBAND) {
                if (_motors) _motors->turn_right(APPROACH_SPEED_PWM / 2);
            } else if (cx < -STEERING_DEADBAND) {
                if (_motors) _motors->turn_left(APPROACH_SPEED_PWM / 2);
            } else {
                if (_motors) _motors->forward(APPROACH_SPEED_PWM / 2);
                else _motors->stop();
            }
            /* Transition to verify after conveyor has run long enough
             * to scoop the waste, or if target is lost. */
            if (_conv && now - _conv_collection_started_ms > COLLECT_MAX_MS) {
                transition(NAV_VERIFY_COLLECT);
            }
            break;
        }

        case NAV_VERIFY_COLLECT:
            /* Stop conveyor after collection attempt. */
            if (_conv) _conv->stop();
            /* Verify collection: bin debris distance should decrease
             * (debris closer to ultrasonic sensor = bin filling up). */
            if (_obs && _obs->left_valid() &&
                _bin_distance_before_collect > 0.0f) {
                float now_dist = _obs->left_cm();
                float drop = _bin_distance_before_collect - now_dist;
                if (drop > 2.0f) {   /* debris moved >2cm closer = collected */
                    uint8_t cls = _last_detection.class_id;
                    if (cls >= 1 && cls <= 3) {
                        _waste_counts[cls]++;
                    }
                }
            }
            _bin_distance_before_collect = -1.0f;
            /* Clear detection state so the boat actually searches for new
             * waste instead of immediately re-targeting the same collected
             * item. The SEARCH state will turn the boat to scan. */
            _have_detection = false;
            _consec_detections = 0;
            memset(&_last_detection, 0, sizeof(_last_detection));
            transition(NAV_SEARCH);
            break;

        case NAV_TARGET_LOST:
            if (_motors) _motors->stop();
            if (_conv) _conv->stop();
            if (_have_detection) {
                transition(NAV_SEARCH);
            } else if (now - _state_enter_ms > TARGET_LOST_SEARCH_MS) {
                transition(NAV_IDLE);
            }
            break;

        case NAV_OBSTACLE_AVOID:
            /* Ultrasonic sensors are bin-status only; this state is a safe
             * stop-and-recover hold. Resume to SEARCH when exited. */
            if (_motors) _motors->stop();
            if (_conv) _conv->stop();
            if (_have_detection) transition(NAV_SEARCH);
            else transition(NAV_IDLE);
            break;

        case NAV_FAULT:
            if (_motors) _motors->stop();
            if (_conv) _conv->stop();
            break;

        case NAV_EMERGENCY_STOP:
            if (_motors) _motors->disable();
            if (_conv) _conv->stop();
            break;

        default:
            if (_motors) _motors->stop();
            break;
    }

    apply_motors_for_state();
}

void Navigation::apply_motors_for_state() {
    /* Manual override takes priority when active and not autonomous.
     * duration_ms == 0 means continuous until an explicit STOP. */
    if (_manual_active && !_autonomous) {
        if (_manual_end_ms != 0 && millis() >= _manual_end_ms) {
            _manual_active = false;
            if (_motors) _motors->stop();
            return;
        }
        if (_motors) _motors->set_motors(_manual_left_dir, _manual_left_pwm,
                                         _manual_right_dir, _manual_right_pwm);
        return;
    }
    /* State machine already applied motors inside the switch; this is a
     * hook for any post-processing. Motors remain at last commanded value
     * until next update. */
    (void)_motors;
}

