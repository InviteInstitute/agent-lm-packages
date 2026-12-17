"""Every tunable number for the trigger rules and the edit-distance cost model lives
here, so there's one place to change them. If these numbers also live somewhere else
that reads the same student data, keep both copies matching or the triggers won't line
up between them."""

# --- APTED edit costs (see distance.VexConfig) ---
# Whole numbers, so every distance is exact. A block's connection to its parent is
# part of the block's node, so moving a block costs EDGE_CHANGE_COST.
BLOCK_DELETE_COST = 1.0
BLOCK_INSERT_COST = 1.0
FIELD_CHANGE_COST = 1.0
TYPE_CHANGE_COST = 1.0
EDGE_CHANGE_COST = 1.0

# --- Trigger thresholds (all defined on each run's integer edit_distance) ---
WHEEL_SPIN_ZERO_RUNS = 6         # >= this many consecutive zero-edit runs -> wheel_spin
STUDY_WHEEL_SPIN_ZERO_RUNS = 3
DAY1_GOAL_KG = 2000
WHEEL_SPIN_THRESHOLDS = {
    "wheel_spin": WHEEL_SPIN_ZERO_RUNS,
    "wheel_spin-day1": STUDY_WHEEL_SPIN_ZERO_RUNS,
    "wheel_spin-dayg": STUDY_WHEEL_SPIN_ZERO_RUNS,
}
RESILIENCE_ZERO_RUNS = 4         # an edit after >= this many zeros -> resilience
INACTIVE_TRIGGER_SECONDS = 240   # idle > this many seconds -> inactive
RE_ALERT_SECONDS = 600           # re-alert a still-idle student after this many seconds.
                                  # Without it, inactive would fire once per session and a
                                  # student who never comes back would only get flagged once.
EXPLORER_EDIT_DISTANCE = 13      # a single run with edit_distance >= this -> explorer
# Largest program (non-shadow blocks, either side) that gets a tree-edit distance.
# APTED is roughly cubic, so a pathological paste of thousands of blocks would stall
# the worker for minutes to hours; past this size the pair is treated as not
# comparable (distance None, like a playground switch). Real runs top out near 180
# blocks (vex prod, 2026-09-25), so this sits at over 3x the largest seen.
MAX_DIFF_BLOCKS = 600
ITERATIVE_EDIT_MIN = 0           # runs with edit_distance > this count toward iterative (so any real edit, >= 1, counts)
ITERATIVE_DEFAULT_THRESHOLD = 6  # count of such runs that fires iterative
# Per-playground Step-by-Step thresholds. Unlisted playgrounds use the default.
ITERATIVE_THRESHOLDS = {"CastleCrasherPlus": 6, "CoralReefRescue": 5, "RoverRescue": 3}

TRIGGER_LABELS = {
    "wheel_spin": "Wheel-spinning",
    "wheel_spin-day1": "Wheel-spinning-day1",
    "wheel_spin-dayg": "Wheel-spinning-dayg",
    "resilience": "Resilience", "inactive": "Inactive",
    "explorer": "Explorer", "iterative": "Step-by-Step",
}

# ==========================================================================
# Episode segmentation
# Pauses are hard boundaries that stop the episodes around them from merging. Soft
# events never make an episode on their own, they just fold into whatever episode is
# around them.
# ==========================================================================
PAUSE_THRESHOLD_S = 300.0             # gap >= this becomes INACTIVE_PAUSE
SHORT_PAUSE_MIN_S = 5.0               # smallest gap that counts as a contextual pause
PAUSE_MAX_S = 86400.0                 # ignore gaps > 24h (likely a session boundary)

# Event types that open an episode, by kind.
CODE_EVENTS = frozenset({"blockMoved", "blockChanged", "blockCreated", "blockDeleted"})
RUN_START_EVENTS = frozenset({"runProject"})
RUN_END_EVENTS = frozenset({"projectEnd"})
RESET_EVENTS = frozenset({"loadProject", "newProject"})

# Event types absorbed into surrounding episodes (no episode of their own).
SOFT_EVENT_TYPES = frozenset({
    "menuOpen", "menuSelect", "menuClose",                                    # nav_ui
    "playgroundOpen", "playgroundClosed", "playgroundHidden",                 # playground_ui
    "playgroundShow", "playgroundReset",
    "playgroundData",                                                         # performance_data
})

# When looking for the "next real event after a RUN" during POST_RUN_PAUSE detection,
# these are the soft events to skip over. Note the menu/nav events are NOT in here on
# purpose: a student poking a menu counts as doing something, so it ends the pause.
POST_RUN_PAUSE_TRANSPARENT_TYPES = frozenset({
    "playgroundOpen", "playgroundClosed", "playgroundHidden",                 # playground_ui
    "playgroundShow", "playgroundReset",
    "playgroundData",                                                         # performance_data
})

