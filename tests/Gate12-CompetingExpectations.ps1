Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Refine.ps1')
# Generic API mechanics controls; not developmental evidence.
class Gate12Referent { [int]$Value }
$checks=0
function Assert-That([bool]$condition,[string]$message){if(!$condition){throw $message};$script:checks++}
$pattern=[Gate12Referent]::new();$observation=[Gate12Referent]::new();$target=[Gate12Referent]::new()
$claim=[pscustomobject]@{Id='r';DependsOn=@();Relation='r';From='a';To='b';OriginalPattern=$pattern;OriginalObservation=$observation;Referents=[object[]]@($observation,$target)}
$e=New-PerceptExpectation -Specimen 'measurement' -RepresentationId 'first' -PredictedOutcome 'A' -ActiveAssumptions @('r') -Justifications @($claim) -Observation $observation
$claim.From='mutated';$claim.Referents[0]=[Gate12Referent]::new()
Assert-That ($e.Justifications['r'].From -ceq 'a') 'Symbolic projection not copied'
Assert-That ([object]::ReferenceEquals($e.Justifications['r'].OriginalPattern,$pattern) -and [object]::ReferenceEquals($e.Justifications['r'].OriginalObservation,$observation)) 'Original referent lost'
Assert-That ([object]::ReferenceEquals($e.Justifications['r'].Referents[0],$observation)) 'Reference array was aliased'
$s=Measure-PerceptSurprise $e 'B' -Observation $target;$a=Get-SurpriseAttribution $s
Assert-That ([object]::ReferenceEquals($a.Pattern[0].OriginalPattern,$pattern) -and [object]::ReferenceEquals($s.Observation,$target) -and $a.CausalResponsibility -ceq 'Unproved') 'Attribution changed evidence or causal status'
$other=New-PerceptExpectation -Specimen 'measurement' -RepresentationId 'second' -PredictedOutcome 'B'
$probe=@(Get-PerceptDiscriminatingExpectations -Expectations @($e,$other) -AlternativeIds @('first','second'))[0]
Assert-That ($probe.Discriminates -and $probe.Partitions.Count -eq 2 -and $probe.Admission -ceq 'NotPerformed') 'Predictions were not distinguished'
Assert-That ([object]::ReferenceEquals($probe.Expectations[0],$e)) 'Partition lost expectation identity'
$incomplete=@(Get-PerceptDiscriminatingExpectations -Expectations @($e) -AlternativeIds @('first','second'))[0]
Assert-That (!$incomplete.Discriminates -and $incomplete.MissingAlternatives.Count -eq 1) 'Missing prediction treated as disagreement'
$source=@($a.Pattern[0],[pscustomobject]@{Relation='r';From='c';To='d';OriginalPattern=$pattern})
$destination=@([pscustomobject]@{Relation='r';From='u';To='v';OriginalObservation=$target},[pscustomobject]@{Relation='r';From='w';To='x';OriginalObservation=$target})
$m=Find-PerceptRoleBinding $source $destination
Assert-That ($m.Status -ceq 'Ambiguous' -and $m.SearchComplete -and $m.Bindings.Count -eq 2 -and $m.EdgeBindings.Count -eq 2) 'Competing maps were discarded'
Assert-That ([object]::ReferenceEquals($m.SourcePattern[0].OriginalPattern,$pattern) -and [object]::ReferenceEquals($m.TargetPattern[0].OriginalObservation,$target)) 'Match lost original evidence'
$partial=Find-PerceptRoleBinding $source $destination -BindingBudget 3
Assert-That ($partial.Status -ceq 'BudgetExhausted' -and !$partial.SearchComplete -and $partial.Bindings.Count -eq 1) 'Partial search claimed uniqueness or lost discovered map'
$store=New-PerceptionStore ([Representation]::new(@())) ([pscustomobject]@{Contradictions=1})
$mutation=[RepresentationMutation]::new('AddFeature',[string[]]@('a'));$mutation.Pattern=$source
$n=$store.RecordTransition($store.Current,(Invoke-ApplyMutation $store.Current.Representation $mutation),@('a'),@(),1,0,'kept',$mutation)
$source[0].From='changed';Assert-That ($n.Proposal.Pattern[0].From -ceq 'a' -and [object]::ReferenceEquals($n.Proposal.Pattern[0].OriginalPattern,$pattern)) 'Store lost referent or aliased edge projection'
$result=Get-AnalogicalPerceptProposals $destination $store
Assert-That ($result.Proposals.Count -eq 2 -and $result.Admission -ceq 'NotPerformed' -and $result.Proposals[0].Mutation.Arguments[0] -cne $result.Proposals[1].Mutation.Arguments[0]) 'Ambiguous executable nominations were collapsed'
$groups=@(Get-AttributedPerceptPatterns @($a,[pscustomobject]@{Pattern=$destination}))
Assert-That ($groups.Count -eq 2 -and $groups[0].Attributions.Count -eq 1 -and $groups[1].Attributions.Count -eq 1) 'Attributed graph shapes collapsed'
"GATE_COMPETING_EXPECTATIONS=PASS; Checks=$checks; Scope=mechanics only"
