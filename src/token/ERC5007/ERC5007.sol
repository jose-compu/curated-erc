// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC5007} from "./IERC5007.sol";

/**
 * @title ERC5007
 * @notice ERC-721 time NFT: each token carries a closed uint64 start and end window.
 * @dev Subclasses mint via {_mintTimeNft}. The window survives transfer; {_burn} clears it.
 */
abstract contract ERC5007 is ERC721, IERC5007 {
    struct TimeWindow {
        uint64 startTime;
        uint64 endTime;
    }

    mapping(uint256 tokenId => TimeWindow) private _times;

    error ERC5007InvalidTimeRange(uint64 startTime, uint64 endTime);

    /// @inheritdoc IERC5007
    function startTime(uint256 tokenId) public view virtual returns (uint64) {
        _requireOwned(tokenId);
        return _times[tokenId].startTime;
    }

    /// @inheritdoc IERC5007
    function endTime(uint256 tokenId) public view virtual returns (uint64) {
        _requireOwned(tokenId);
        return _times[tokenId].endTime;
    }

    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return interfaceId == type(IERC5007).interfaceId || super.supportsInterface(interfaceId);
    }

    /**
     * @dev Writes the window, then calls {ERC721._mint}. Not {_safeMint}.
     *      OpenZeppelin 5.5 `_mint` does not call the receiver. A hook in `_update`
     *      therefore observes the stored window. A revert rolls the write back.
     */
    function _mintTimeNft(address to, uint256 tokenId, uint64 startTime_, uint64 endTime_) internal virtual {
        if (startTime_ > endTime_) {
            revert ERC5007InvalidTimeRange(startTime_, endTime_);
        }
        _times[tokenId] = TimeWindow(startTime_, endTime_);
        _mint(to, tokenId);
    }

    /// @dev Clears the window before burn via {_update}. A transfer does not clear the window.
    function _update(address to, uint256 tokenId, address auth) internal virtual override returns (address) {
        if (to == address(0)) {
            delete _times[tokenId];
        }
        return super._update(to, tokenId, auth);
    }
}
