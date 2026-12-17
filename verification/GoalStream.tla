---------------------------- MODULE GoalStream ----------------------------
EXTENDS Naturals, Sequences

\* GoalProfileStream stores parallel lists of input records and computed runs.
\* Index i in these sequences corresponds to Python run i - 1.
CONSTANT Limit
VARIABLES records, runs, pending, retired
vars == <<records, runs, pending, retired>>
Weights == {"0 kg", "2000 kg"}
Missing == "missing"
Released == 0
Profile(i, w) == [id |-> i, weight |-> w]

Init == /\ records = <<>>
        /\ runs = <<>>
        /\ pending = {}
        /\ retired = {}

Push(w) ==
    LET i == Len(records) + 1 IN
    /\ i <= Limit
    /\ records' = Append(records, i)
    /\ runs' = Append(runs, Profile(i, w))
    /\ UNCHANGED <<pending, retired>>

\* pending represents data in transit outside the stream. The host can
\* submit a correction, repeat an outcome or send it before the run exists.
Queue(i, w) ==
    /\ pending' = pending \cup {<<i, w>>}
    /\ UNCHANGED <<records, runs, retired>>

Associate(i, w) ==
    /\ <<i, w>> \in pending
    /\ pending' = pending \ {<<i, w>>}
    /\ runs' = IF i \in DOMAIN records /\ records[i] # Released
               THEN [runs EXCEPT ![i] = Profile(records[i], w)]
               ELSE runs
    /\ UNCHANGED <<records, retired>>

Release(i) ==
    /\ i \in DOMAIN runs
    /\ records' = [records EXCEPT ![i] = Released]
    /\ runs' = [runs EXCEPT ![i] = Released]
    /\ retired' = retired \cup {i}
    /\ UNCHANGED pending

Next == \/ \E w \in Weights \cup {Missing} : Push(w)
        \/ \E i \in 1..Limit : Release(i)
        \/ \E i \in 1..Limit, w \in Weights : Queue(i, w) \/ Associate(i, w)

Spec == Init /\ [][Next]_vars

StableIndices ==
    /\ Len(records) = Len(runs)
    /\ retired \subseteq DOMAIN runs
    /\ \A i \in DOMAIN runs :
         IF i \in retired
         THEN runs[i] = Released /\ records[i] = Released
         ELSE records[i] = i /\ runs[i] \in {Profile(i,w) : w \in Weights \cup {Missing}}

\* Delivery can update only the addressed slot. An outcome sent too
\* early or after release cannot change any profile.
Delivery ==
    \A p \in pending \ pending' :
        LET i == p[1] IN
        IF i \in DOMAIN runs \ retired
        THEN runs' = [runs EXCEPT ![i] = Profile(i, p[2])]
        ELSE runs' = runs

PreserveOthers ==
    \A i \in DOMAIN runs :
        (i \notin retired' /\ pending \subseteq pending') => runs'[i] = runs[i]

StableSlots ==
    /\ Len(runs) <= Len(runs')
    /\ retired \subseteq retired'

Isolation == [][StableSlots /\ Delivery /\ PreserveOthers]_vars
=============================================================================
