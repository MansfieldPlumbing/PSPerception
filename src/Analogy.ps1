Set-StrictMode -Version Latest

function Get-RefinementEvidenceIdentity {
    param([Parameter(Mandatory)][array]$Experience,[Parameter(Mandatory)][Representation]$Representation)
    # Cache only bounded primitive observations. Unsupported state disables reuse.
    if ($Experience.Count -gt 4096 -or $Representation.Features.Count -gt 64) { return '' }
    $text=[Text.StringBuilder]::new()
    [void]$text.Append('LexicographicAdmission-v1;')
    [void]$text.Append($PSVersionTable.PSVersion.ToString()+';')
    [void]$text.Append([Runtime.InteropServices.RuntimeInformation]::FrameworkDescription+';')
    [void]$text.Append([System.Management.Automation.PSObject].Assembly.ManifestModule.ModuleVersionId.ToString()+';')
    [void]$text.Append([object].Assembly.ManifestModule.ModuleVersionId.ToString()+';')
    [void]$text.Append([Globalization.CultureInfo]::CurrentCulture.Name+';')
    [void]$text.Append('features:'+ $Representation.Features.Count.ToString()+';')
    foreach ($feature in $Representation.Features) {
        if ($feature.Length -gt 4096) { return '' }
        [void]$text.Append($feature.Length.ToString()+':'+$feature)
    }
    [void]$text.Append('records:'+ $Experience.Count.ToString()+';')
    foreach ($record in $Experience) {
        $values=[Collections.Generic.List[object]]::new()
        foreach ($field in @('SpecimenName','Action','ActualDelta')) {
            $property=$record.PSObject.Properties[$field]
            $values.Add($field);$values.Add($(if ($null -ne $property) {$property.Value} else {$null}))
        }
        $properties=@($record.CanonicalBefore.PSObject.Properties | Sort-Object Name -CaseSensitive)
        if ($properties.Count -gt 64) { return '' }
        $values.Add('CanonicalBefore');$values.Add($properties.Count)
        foreach ($property in $properties) { $values.Add($property.Name);$values.Add($property.Value) }
        foreach ($value in $values) {
            $part=if ($null -eq $value) { 'null' }
                elseif ($value -is [string]) { 'string:'+ $value }
                elseif ($value -is [int]) { 'int:'+ $value.ToString([Globalization.CultureInfo]::InvariantCulture) }
                elseif ($value -is [long]) { 'long:'+ $value.ToString([Globalization.CultureInfo]::InvariantCulture) }
                elseif ($value -is [bool]) { 'bool:'+ $value.ToString() }
                else { return '' }
            if ($part.Length -gt 4096 -or $text.Length+$part.Length+16 -gt 1048576) { return '' }
            [void]$text.Append($part.Length.ToString()+':'+$part)
        }
        [void]$text.Append(';record;')
    }
    # Include the authored admission/predictor implementation in rejection scope.
    foreach ($name in @('Refine.ps1','Prediction.ps1','Representation.ps1','Proposal.ps1','ObservationRecord.ps1','Analogy.ps1','Expectations.ps1')) {
        [void]$text.Append((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $name) -Algorithm SHA256).Hash)
    }
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text.ToString())))
}

function Get-PerceptProposalHistory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][RepresentationMutation]$Mutation,[Parameter(Mandatory)][PerceptionStore]$Store,[string]$EvidenceIdentity,[ValidateRange(1,4096)][int]$NodeBudget=256)
    $rejections=0;$inspected=0;$sources=[Collections.Generic.List[string]]::new()
    if (-not $EvidenceIdentity) { return [pscustomobject]@{ReusableRejections=0;NodesInspected=0;SourceNodes=@();Scope='Unavailable';Truncated=$false} }
    for ($i=$Store.AllNodes.Count-1;$i -ge 0 -and $inspected -lt $NodeBudget;$i--) {
        $inspected++;$node=$Store.AllNodes[$i]
        if ($node.Outcome -cne 'rejected' -or $node.Parents.Count -eq 0 -or $node.Parents[0].Id -cne $Store.Current.Id -or $node.Proposal -isnot [RepresentationMutation]) { continue }
        $prior=$node.Proposal
        if (-not $prior.ReusableRejection -or $prior.EvidenceIdentity -cne $EvidenceIdentity -or $prior.Verb -cne $Mutation.Verb -or $prior.Arguments.Count -ne $Mutation.Arguments.Count) { continue }
        $same=$true
        for ($j=0;$j -lt $prior.Arguments.Count;$j++) { if ($prior.Arguments[$j] -cne $Mutation.Arguments[$j]) { $same=$false;break } }
        if ($same) { $rejections++;$sources.Add($node.Id) }
    }
    [pscustomobject]@{ReusableRejections=$rejections;NodesInspected=$inspected;SourceNodes=$sources.ToArray();Scope='SameRepresentationEvidenceAndAdmission';Truncated=($Store.AllNodes.Count -gt $inspected)}
}

function Test-PerceptRelationPattern {
    param([object[]]$Pattern)
    if ($Pattern.Count -eq 0 -or $Pattern.Count -gt 8) { throw 'A relation pattern requires one to eight edges.' }
    $edges=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($edge in $Pattern) {
        foreach ($field in @('Relation','From','To')) {
            $value=$edge.$field
            if ($value -isnot [string] -or $value.Length -eq 0 -or $value.Length -gt 256) { throw 'Invalid relation pattern field.' }
        }
        # Length prefixes preserve identity even when role text contains separators.
        $identity=($edge.Relation.Length.ToString()+':'+$edge.Relation+$edge.From.Length.ToString()+':'+$edge.From+$edge.To.Length.ToString()+':'+$edge.To)
        if (-not $edges.Add($identity)) { throw 'Duplicate relation edge.' }
    }
}

function Find-PerceptRoleBinding {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$SourcePattern,[Parameter(Mandatory)][object[]]$TargetPattern,[ValidateRange(1,4096)][int]$BindingBudget=256,[switch]$InferRelationBindings)
    Test-PerceptRelationPattern $SourcePattern
    Test-PerceptRelationPattern $TargetPattern
    if ($SourcePattern.Count -ne $TargetPattern.Count) { return [pscustomobject]@{Status='DifferentTopology';Bindings=@();RelationBindings=@();EdgeBindings=@();BindingAttempts=0;SearchComplete=$true;SourcePattern=@($SourcePattern | ForEach-Object { Copy-PerceptRelationEdge $_ });TargetPattern=@($TargetPattern | ForEach-Object { Copy-PerceptRelationEdge $_ });RelationEquivalence='NotProved'} }
    $stack=[Collections.Generic.Stack[object]]::new()
    $stack.Push([pscustomobject]@{Index=0;Map=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal);RelationMap=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal);Used=[int[]]@()})
    $attempts=0;$solutions=[Collections.Generic.List[object]]::new();$relationSolutions=[Collections.Generic.List[object]]::new();$edgeSolutions=[Collections.Generic.List[object]]::new();$complete=$true
    while ($stack.Count -gt 0) {
        $state=$stack.Pop()
        if ($state.Index -eq $SourcePattern.Count) {
            $solutions.Add($state.Map)
            $relationSolutions.Add($state.RelationMap)
            $edgeSolutions.Add([int[]]$state.Used.Clone())
            continue
        }
        $source=$SourcePattern[$state.Index]
        for ($i=0;$i -lt $TargetPattern.Count;$i++) {
            if ($i -in $state.Used) { continue }
            $target=$TargetPattern[$i]
            if (-not $InferRelationBindings -and -not [StringComparer]::Ordinal.Equals($source.Relation,$target.Relation)) { continue }
            $attempts++
            if ($attempts -gt $BindingBudget) { $complete=$false;break }
            $map=[Collections.Generic.Dictionary[string,string]]::new($state.Map,[StringComparer]::Ordinal)
            $relationMap=[Collections.Generic.Dictionary[string,string]]::new($state.RelationMap,[StringComparer]::Ordinal)
            if ($InferRelationBindings) {
                if ($relationMap.ContainsKey($source.Relation)) {
                    if (-not [StringComparer]::Ordinal.Equals($relationMap[$source.Relation],$target.Relation)) { continue }
                } else {
                    if ($relationMap.ContainsValue($target.Relation)) { continue }
                    $relationMap.Add($source.Relation,$target.Relation)
                }
            }
            $valid=$true
            foreach ($pair in @(@($source.From,$target.From),@($source.To,$target.To))) {
                if ($map.ContainsKey($pair[0])) {
                    if (-not [StringComparer]::Ordinal.Equals($map[$pair[0]],$pair[1])) { $valid=$false;break }
                } else {
                    if ($map.ContainsValue($pair[1])) { $valid=$false;break }
                    $map.Add($pair[0],$pair[1])
                }
            }
            if ($valid) { $stack.Push([pscustomobject]@{Index=$state.Index+1;Map=$map;RelationMap=$relationMap;Used=[int[]]@($state.Used+$i)}) }
        }
        if (-not $complete) { break }
    }
    [pscustomobject]@{Status=$(if (-not $complete) {'BudgetExhausted'} elseif ($solutions.Count -gt 1) {'Ambiguous'} elseif ($solutions.Count -eq 1) {'Matched'} else {'DifferentTopology'});Bindings=$solutions.ToArray();RelationBindings=$relationSolutions.ToArray();EdgeBindings=$edgeSolutions.ToArray();BindingAttempts=[Math]::Min($attempts,$BindingBudget);SearchComplete=$complete;SourcePattern=@($SourcePattern | ForEach-Object { Copy-PerceptRelationEdge $_ });TargetPattern=@($TargetPattern | ForEach-Object { Copy-PerceptRelationEdge $_ });RelationEquivalence='NotProved'}
}

# Group only identical symbolic graph shapes; original witnesses remain distinct.
# This is not an equivalence judgment about their referents.
function Get-AttributedPerceptPatterns {
    param([object[]]$Attributions)
    $groups=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($attribution in $Attributions) {
        if ($attribution.Pattern.Count -eq 0) { continue }
        $keys=[string[]]@(foreach ($edge in $attribution.Pattern) { $edge.Relation.Length.ToString()+':'+$edge.Relation+$edge.From.Length.ToString()+':'+$edge.From+$edge.To.Length.ToString()+':'+$edge.To })
        [Array]::Sort($keys,[StringComparer]::Ordinal)
        $key=[string]::Join('', $keys)
        if (-not $groups.ContainsKey($key)) {
            $matchable=$true;$reason=''
            try { Test-PerceptRelationPattern $attribution.Pattern } catch { $matchable=$false;$reason=$_.Exception.Message }
            $groups.Add($key,[pscustomobject]@{Pattern=$attribution.Pattern;Attributions=[Collections.Generic.List[object]]::new();Matchable=$matchable;SkipReason=$reason})
        }
        $groups[$key].Attributions.Add($attribution)
    }
    foreach ($group in $groups.Values) { [pscustomobject]@{Pattern=$group.Pattern;Attributions=$group.Attributions.ToArray();Matchable=$group.Matchable;SkipReason=$group.SkipReason} }
}

function Get-AnalogicalPerceptProposals {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Pattern,[Parameter(Mandatory)][PerceptionStore]$Store,[ValidateRange(1,4096)][int]$BindingBudget=256,[ValidateRange(1,4096)][int]$NodeBudget=256,[switch]$InferRelationBindings)
    Test-PerceptRelationPattern $Pattern
    $proposals=[Collections.Generic.List[object]]::new();$matches=[Collections.Generic.List[object]]::new();$attempts=0;$status='Completed'
    # Only current-path retained percepts are knowledge; abandoned kept branches are not active.
    $path=[Collections.Generic.List[PerceptionProvenanceNode]]::new();$node=$Store.Current
    $visited=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    while ($null -ne $node) {
        if (-not $visited.Add($node.Id)) { throw 'Provenance ancestry contains a cycle or duplicate identity.' }
        if ($path.Count -ge $NodeBudget) { $status='NodeBudgetExhausted';break }
        $path.Add($node);$node=if ($node.Parents.Count -gt 0) {$node.Parents[0]} else {$null}
    }
    foreach ($node in $path) {
        if ($node.Outcome -cne 'kept' -or $node.Proposal -isnot [RepresentationMutation]) { continue }
        $groups=@($node.Proposal.AttributedPatterns)
        if ($groups.Count -eq 0 -and $node.Proposal.Pattern.Count -gt 0) { $groups=@([pscustomobject]@{Pattern=$node.Proposal.Pattern;Attributions=@();Matchable=$true;SkipReason=''}) }
        foreach ($group in $groups) {
        if (-not $group.Matchable) { $matches.Add([pscustomobject]@{SourceNode=$node.Id;SourceGroup=$group;Match=$null;Status='UnsupportedGraph'});continue }
        $remaining=$BindingBudget-$attempts
        if ($remaining -le 0) { $status='BindingBudgetExhausted';break }
        $match=Find-PerceptRoleBinding $group.Pattern $Pattern -BindingBudget $remaining -InferRelationBindings:$InferRelationBindings
        $attempts+=$match.BindingAttempts
        $matches.Add([pscustomobject]@{SourceNode=$node.Id;SourceGroup=$group;Match=$match})
        if ($match.Status -ceq 'BudgetExhausted') { $status='BindingBudgetExhausted';break }
        if ($match.Status -cnotin @('Matched','Ambiguous')) { continue }
        for ($bindingIndex=0;$bindingIndex -lt $match.Bindings.Count;$bindingIndex++) {
        $map=$match.Bindings[$bindingIndex];$arguments=[Collections.Generic.List[string]]::new();$applicable=$true
        foreach ($argument in $node.Proposal.Arguments) {
            if (-not $map.ContainsKey($argument)) { $applicable=$false;break }
            $arguments.Add($map[$argument])
        }
        if (-not $applicable) { continue }
        $mutation=[RepresentationMutation]::new($node.Proposal.Verb,$arguments.ToArray())
        $mutation.Pattern=@($Pattern | ForEach-Object { Copy-PerceptRelationEdge $_ })
        $mutation.Evidence=[string[]]@($node.Proposal.Evidence)
        $proposals.Add([pscustomobject]@{Mutation=$mutation;SourceNode=$node.Id;RoleBindings=$map;RelationBindings=$match.RelationBindings[$bindingIndex];EdgeBindings=$match.EdgeBindings[$bindingIndex];BindingStatus=$match.Status;RelationEquivalence='NotProved';Status='ProposalOnly';Match=$match})
        }
        }
        if ($status -ceq 'BindingBudgetExhausted') { break }
    }
    [pscustomobject]@{Proposals=$proposals.ToArray();Matches=$matches.ToArray();BindingAttempts=$attempts;NodesVisited=$path.Count;SearchStatus=$status;Admission='NotPerformed'}
}
