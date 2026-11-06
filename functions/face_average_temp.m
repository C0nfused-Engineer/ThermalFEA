function T_face = face_average_temp(T_hist, faces)
% AVERAGE_TO_FACES  Average nodal values to face centroids.
%
%   T_hist  - nNodes x nSnapshots (or nNodes x 1 for single timestep)
%   faces   - nFaces x 3 connectivity
%
%   Returns:
%   T_face  - nFaces x nSnapshots face-averaged values

    T_face = (T_hist(faces(:,1), :) + ...
              T_hist(faces(:,2), :) + ...
              T_hist(faces(:,3), :)) / 3;

    fprintf('Averaged %d nodes to %d faces over %d snapshots\n', ...
        size(T_hist,1), size(faces,1), size(T_hist,2));
end