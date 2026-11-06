function q_norm = normalize_flux(q_hist, inner_faces, node_m)
% NORMALIZE_FLUX  Normalize nodal heat flux by surrounding face area.
%
%   q_hist     - nNodes x nSnapshots matrix of raw nodal flux
%   inner_faces - nFaces x 3 connectivity of heated surface faces
%   node_m     - nNodes x 3 node coordinates (metres)
%
%   Returns:
%   q_norm     - nNodes x nSnapshots area-normalised flux (W/m²)

    %% --- Face areas ---
    v1 = node_m(inner_faces(:,1), :);
    v2 = node_m(inner_faces(:,2), :);
    v3 = node_m(inner_faces(:,3), :);

    face_areas = 0.5 * vecnorm(cross(v2-v1, v3-v1, 2), 2, 2);   % nFaces x 1

    %% --- Nodal area accumulation ---
    nNodes    = size(node_m, 1);
    node_area = zeros(nNodes, 1);

    for n = 1:3
        node_area = node_area + accumarray(inner_faces(:,n), face_areas, [nNodes, 1]);
    end

    % Nodes not on the inner surface legitimately have zero area.  Flooring
    % at eps (~2.22e-16) instead of excluding them turned q_hist ./ area
    % into ~1e14 W/m2 garbage for every off-surface node -- those never
    % represent real flux, they're just unused vertices as far as the
    % heated-surface quantity is concerned.  Mark them NaN so downstream
    % min/max/plotting (with 'omitnan') ignore them instead of being
    % dominated by them.
    off_surface = (node_area == 0);
    node_area(off_surface) = 1;   % dummy nonzero denominator, value discarded below

    %% --- Normalise ---
    q_norm = q_hist ./ node_area;
    q_norm(off_surface, :) = NaN;

    fprintf('Flux normalisation complete.\n');
    fprintf('  Raw flux range:  %.2f to %.2f\n', min(q_hist(:)), max(q_hist(:)));
    fprintf('  Norm flux range: %.2f to %.2f W/m² (%d/%d nodes off heated surface, excluded)\n', ...
        min(q_norm(:), [], 'omitnan'), max(q_norm(:), [], 'omitnan'), sum(off_surface), nNodes);
end